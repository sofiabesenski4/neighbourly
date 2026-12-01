module ContentPipeline
  # Orchestrates the full ingestion pipeline for a Source:
  # fetch -> parse -> embed -> upsert documents.
  #
  # Two modes:
  #   Ingester.new(source).call           — fetches content from source URL
  #   Ingester.new(source).ingest(string) — ingests raw content directly (file upload)
  class Ingester
    # What a changed row no longer says is cleared from its service. The
    # service forgets an earlier confirmation itself, only if a detail it
    # vouched for now reads differently.
    CLEARED_SERVICE_FIELDS = %i[description hours phone email website]
      .index_with(nil).merge(closed: false, additional_details: {}).freeze
    CLEARED_ADDRESS_FIELDS = %i[street_address city province postal_code country].index_with(nil).freeze

    # confirmed_by is the person uploading the content. Everything their
    # upload brings in counts as signed off by them, changed or not.
    def initialize(source, confirmed_by: nil)
      @source = source
      @confirmed_by = confirmed_by
      @parser = parser_for(source)
    end

    # Fetch from the source URL and ingest.
    def call
      raw_content = Fetcher.new(@source).call
      ingest(raw_content)
    end

    # Ingest raw content directly (e.g. from a file upload).
    def ingest(raw_content)
      Rails.logger.info "[ContentPipeline] Ingesting source: #{@source.name} (#{@source.source_type})"

      chunks = parse(raw_content)

      Rails.logger.info "[ContentPipeline] Parsed #{chunks.size} chunks from #{@source.name}"

      written = []
      @uploaded = []
      one_import_at_a_time do
        chunks.each_with_index do |chunk, index|
          document = upsert_document(chunk)
          written << document if document
          Rails.logger.info "[ContentPipeline] Embedded chunk #{index + 1}/#{chunks.size}"
        end
      ensure
        # Rows saved before a later row fails are kept, so they are enriched
        # and confirmed too.
        confirm_uploaded
        enqueue_enrichment(written) if @source.enrich_documents?
      end
      @source.update!(last_fetched_at: Time.current)

      Rails.logger.info "[ContentPipeline] Finished ingesting #{@source.name}: #{chunks.size} documents"
      chunks.size
    end

    # Parse raw content into document chunks without writing anything. Raises
    # Parsers::ParseError when the content cannot be read.
    def parse(raw_content)
      @parser.parse(raw_content)
    end

    private

    # Signs off each version this upload wrote or sent again unchanged, while
    # it is still current. A service now backed by something newer, like a
    # later form entry or another import's version, isn't vouched for by it.
    def confirm_uploaded
      return if @confirmed_by.nil? || @uploaded.empty?

      ServiceDocument.current.where(document_id: @uploaded)
        .update_all(confirmed_at: Time.current, confirmed_by_id: @confirmed_by.id, confirmation_method: "upload")
    end

    # CSV rows arrive as raw "Header: value" text. Each row this run wrote
    # gets its own job to summarize and categorize it, so one slow or failed
    # LLM call does not hold up the rest. Queued here so uploads and URL
    # refreshes alike get enriched. Rows left waiting by earlier runs are
    # caught up by sources:enrich.
    def enqueue_enrichment(documents)
      documents.each_slice(1000) do |batch|
        ActiveJob.perform_all_later(batch.map { |document| EnrichDocumentJob.new(document) })
      end
    end

    def parser_for(source)
      case source.source_type
      when "html"
        Parsers::Html.new(source)
      when "csv"
        Parsers::Csv.new(source)
      else
        raise ArgumentError, "Unknown source type: #{source.source_type}"
      end
    end

    # Imports of one source run one at a time, however they were started,
    # so two can't both add the first version of a new row, or each compare
    # a row with a version the other is replacing. It is a database lock held
    # outside any transaction, so each row is still saved as it goes.
    IMPORT_LOCK = 7417

    def one_import_at_a_time
      connection = ActiveRecord::Base.connection
      connection.select_value("SELECT pg_advisory_lock(#{IMPORT_LOCK}, #{Integer(@source.id)})")
      yield
    ensure
      connection&.select_value("SELECT pg_advisory_unlock(#{IMPORT_LOCK}, #{Integer(@source.id)})")
    end

    def upsert_document(chunk)
      document = newest_version(chunk[:external_id]) || @source.documents.build(external_id: chunk[:external_id])
      return write_document(document, chunk) if document.new_record?

      # Enrichment may save this row while it is being replaced. Locking
      # reloads it, so a summary of the old row cannot survive on the new one.
      document.with_lock { write_document(document, chunk) }
    end

    # A row's newest version is the one a re-import compares with.
    def newest_version(external_id)
      @source.documents.where(external_id: external_id).order(:id).last
    end

    # Returns the document when enrichment may still be due for it, or nil
    # when an unchanged enriched row was kept as it was.
    def write_document(document, chunk)
      # An unchanged row is left as it is, so it keeps the summary and
      # categories enrichment gave it, and admins' edits to its service. It
      # only gets a service when it has none, as when an admin deleted it. Web
      # page chunks are always written: their metadata doesn't hold their text.
      if chunk[:service] && document.persisted? && Document.same_row?(document.metadata, chunk[:metadata])
        write_service(document, chunk) if document.service.nil?
        @uploaded << document.id
        return document.enriched_at? ? nil : document
      end

      # A row that backs a service is kept as it was, as a record of what the
      # service said. A changed row is a new version of it. Web page chunks
      # back no service, so they are rewritten in place.
      previous = document if chunk[:service] && document.persisted?
      document = @source.documents.build(external_id: chunk[:external_id]) if previous
      document.enriched_at = nil
      # The address is set again from what this row gives, which clears any
      # parts enrichment filled in for the old row.
      document.assign_address(**chunk[:address]) if chunk[:address]
      document.title = chunk[:title]
      document.content = chunk[:content]
      document.metadata = chunk[:metadata]
      # One transaction, so a row never ends up with a document but no
      # service, or a service read from an older version of the row.
      Document.transaction do
        document.save_with_category_names!(chunk[:categories] || [])
        write_service(document, chunk, service: previous&.service)
      end
      @uploaded << document.id if chunk[:service]
      document
    end

    # The service this row describes, linked to the organization it names.
    # Like the resource, it is set again from a changed row, clearing what
    # enrichment filled in, and the row's newest version backs it.
    def write_service(document, chunk, service: document.service)
      return unless chunk[:service]

      service ||= @source.services.build
      service.assign_attributes(CLEARED_SERVICE_FIELDS.merge(chunk[:service]))
      write_service_address(service, chunk[:address] || {})
      # A service stays with its organization while the row names it by any
      # name it has had, even if another organization now uses an old one.
      name = chunk.dig(:organization, :name)
      service.organization = Organization.for_name(name, source: @source) unless service.organization&.goes_by?(name)
      service.categories = document.categories
      service.save!
      service.back_with!(document, via: "import", by: @confirmed_by)
    end

    # The service's address is where the row says, the same as the resource's.
    # Coordinates are only replaced when the row gives them, so a lookup
    # already made for the same address is kept.
    def write_service_address(service, row_address)
      location = row_address.slice(*CLEARED_ADDRESS_FIELDS.keys).compact_blank
      coordinates = row_address.slice(:lat, :lng).compact_blank
      return if service.address.nil? && location.empty? && coordinates.empty?

      (service.address || service.build_address).assign_attributes(CLEARED_ADDRESS_FIELDS.merge(location).merge(coordinates))
    end
  end
end
