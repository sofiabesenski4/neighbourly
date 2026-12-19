module ContentPipeline
  # Orchestrates the full ingestion pipeline for a Source:
  # fetch -> parse -> embed -> upsert documents.
  #
  # Two modes:
  #   Ingester.new(source).call           — fetches content from source URL
  #   Ingester.new(source).ingest(string) — ingests raw content directly (file upload)
  class Ingester
    # What a changed row no longer says is cleared from its service, along
    # with what AI filled in for the old row, which it fills in again.
    CLEARED_SERVICE_FIELDS = %i[description hours phone email website enriched_at]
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

      waiting = []
      @uploaded = Set.new
      one_import_at_a_time do
        if @source.html?
          refresh_page(chunks)
        else
          chunks.each_with_index do |chunk, index|
            service = upsert_document(chunk)
            waiting << service if service
            Rails.logger.info "[ContentPipeline] Embedded chunk #{index + 1}/#{chunks.size}"
          end
        end
      ensure
        # Rows saved before a later row fails are kept, so their services are
        # filled in and confirmed too.
        confirm_uploaded
        enqueue_enrichment(waiting)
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

    # Signs off each service whose current version is one this upload wrote
    # or sent again unchanged, or what AI filled in from one. A service now
    # backed by something a person wrote since, like a later form entry, or
    # by another import's version, isn't vouched for by it.
    def confirm_uploaded
      return if @confirmed_by.nil? || @uploaded.empty?

      Service.where(id: ServiceDocument.where(document_id: @uploaded.to_a).select(:service_id)).find_each do |service|
        # Locked, as AI's version is written under the same lock, so the
        # sign-off lands on whichever version is current once AI is done.
        service.with_lock do
          link = service.current_service_document
          backing = service.service_documents.reject { |version| version.submitted_via == "ai" }.last
          next unless link && backing && @uploaded.include?(backing.document_id)

          link.update_columns(confirmed_at: Time.current, confirmed_by_id: @confirmed_by.id, confirmation_method: "upload")
        end
      rescue ActiveRecord::RecordNotFound
        # Deleted since this upload wrote it, so there is nothing to sign
        # off. The rest of the upload is still signed off and filled in.
        next
      end
    end

    # A web page goes in whole or not at all, so a failure partway never
    # leaves some of its new text in search beside parts it no longer says.
    # Every chunk is embedded before anything is written, so a slow or
    # failing embedding provider holds no rows and changes nothing.
    def refresh_page(chunks)
      documents = @source.documents.where(external_id: chunks.pluck(:external_id)).order(:id).index_by(&:external_id)
      embeddings = chunks.each_with_index.to_h do |chunk, index|
        document = documents[chunk[:external_id]]
        # Unchanged text stays as it is in search, or out of it, as when a
        # moderator removed it after a report.
        unchanged = document&.content == chunk[:content]
        Rails.logger.info "[ContentPipeline] Embedded chunk #{index + 1}/#{chunks.size}"
        [chunk[:external_id], unchanged ? document.embedding : ContentPipeline::Embedder.embed(chunk[:content])]
      end

      Document.transaction do
        chunks.each do |chunk|
          document = documents[chunk[:external_id]] || @source.documents.build(external_id: chunk[:external_id])
          document.assign_attributes(chunk.slice(:title, :content, :metadata).merge(embedding: embeddings[chunk[:external_id]]))
          document.save_with_category_names!(chunk[:categories] || [])
        end
        withdraw_dropped_page_chunks(chunks)
      end
    end

    # Chunks a web page no longer has are taken out of search, so chat stops
    # citing what the page used to say. They are kept for the reports and
    # chat citations made from them. One the page has again goes back in
    # once its text differs from what was taken out.
    # A page that came back empty is left in search, as it is more likely
    # broken than emptied.
    def withdraw_dropped_page_chunks(chunks)
      return if chunks.empty?

      @source.documents.where.not(external_id: chunks.pluck(:external_id)).update_all(embedding: nil)
    end

    # Each service this run left waiting for AI gets its own job, so one slow
    # or failed model call does not hold up the rest. Queued here so uploads
    # and URL refreshes alike are filled in. Services left waiting by earlier
    # runs are caught up by sources:enrich.
    def enqueue_enrichment(services)
      services.each_slice(1000) do |batch|
        ActiveJob.perform_all_later(batch.map { |service| EnrichServiceJob.new(service) })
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
    # outside any transaction, so each row of a file is still saved as it
    # goes. A web page is saved whole, in refresh_page.
    IMPORT_LOCK = 7417

    # Uncached, as a second import of the source in the same job or script
    # would otherwise be handed the first one's answer and never take the lock.
    def one_import_at_a_time
      connection = ActiveRecord::Base.connection
      connection.uncached { connection.select_value(ActiveRecord::Base.sanitize_sql_array(["SELECT pg_advisory_lock(?, ?)", IMPORT_LOCK, @source.id])) }
      yield
    ensure
      connection&.uncached { connection.select_value(ActiveRecord::Base.sanitize_sql_array(["SELECT pg_advisory_unlock(?, ?)", IMPORT_LOCK, @source.id])) }
    end

    def upsert_document(chunk)
      document = newest_version(chunk[:external_id]) || @source.documents.build(external_id: chunk[:external_id])
      # Rows are no longer filled in by AI, and imports of a source run one at
      # a time, so nothing else writes a row while it is compared.
      write_document(document, chunk)
    end

    # A row's newest version is the one a re-import compares with.
    def newest_version(external_id)
      @source.documents.where(external_id: external_id).order(:id).last
    end

    # Returns the row's service when it is waiting for AI, or nil.
    def write_document(document, chunk)
      # An unchanged row is left as it is, so its service keeps what AI and
      # people filled in. It only gets a service when it has none, as when an
      # admin deleted it.
      if chunk[:service] && document.persisted? && Document.same_row?(document.metadata, chunk[:metadata])
        service = document.service || back_new_service_with(document, chunk)
        @uploaded << document.id
        return waiting_service(request_enrichment(service))
      end

      # A row that backs a service is kept as it was, as a record of what the
      # service said. A changed row is a new version of it.
      previous = document if chunk[:service] && document.persisted?
      document = @source.documents.build(external_id: chunk[:external_id]) if previous
      # The new version's address is what this row gives.
      document.assign_address(**chunk[:address]) if chunk[:address]
      document.title = chunk[:title]
      document.content = chunk[:content]
      document.metadata = chunk[:metadata]
      # One transaction, so a row never ends up with a document but no
      # service, or a service read from an older version of the row.
      service = Document.transaction do
        document.save_with_category_names!(chunk[:categories] || [])
        write_service(document, chunk, service: previous&.service)
      end
      @uploaded << document.id if chunk[:service]
      waiting_service(service)
    end

    # A row whose service an admin deleted gets a new one. The row was taken
    # out of search with the old service, so it goes back in, and the new
    # service is only saved if it does.
    def back_new_service_with(document, chunk)
      Document.transaction do
        document.update!(embedding: ContentPipeline::Embedder.embed(document.content)) if document.embedding.nil?
        write_service(document, chunk)
      end
    end

    # A source that started using AI after this row was imported asks for its
    # service to be filled in, once, on behalf of whoever uploaded the row.
    # Returns the service, or nil when it was deleted meanwhile, so the rest
    # of the upload still goes in.
    def request_enrichment(service)
      return service unless @source.enrich_documents? && service

      # Checked under the lock, so AI finishing, or someone asking for it,
      # meanwhile isn't overwritten.
      service.with_lock do
        next if service.enrichment_requested? || service.enriched_at

        service.request_enrichment(by: @confirmed_by)
        service.save!
      end
      service
    rescue ActiveRecord::RecordNotFound
      nil
    end

    def waiting_service(service)
      service if service&.awaiting_enrichment?
    end

    # The service this row describes, linked to the organization it names.
    # It is set again from a changed row, clearing what AI filled in, and the
    # row's newest version backs it. A source that uses AI asks for it to be
    # filled in again, on behalf of whoever uploaded the row. Returns the
    # service.
    def write_service(document, chunk, service: document.service)
      return unless chunk[:service]

      # AI may have filled the service in since it was loaded. Locking reloads
      # it, so clearing what AI wrote clears it for real.
      service = service&.lock! || @source.services.build
      service.assign_attributes(CLEARED_SERVICE_FIELDS.merge(chunk[:service]))
      service.enrichment_requested = @source.enrich_documents?
      service.enrichment_requested_by = @confirmed_by if @source.enrich_documents?
      # AI names a service whose row had no name column. Without it, the
      # row's title, its first value, has to do.
      service.name ||= document.title unless service.awaiting_enrichment?
      write_service_address(service, chunk[:address] || {})
      # A service stays with its organization while the row names it by any
      # name it has had, even if another organization now uses an old one.
      name = chunk.dig(:organization, :name)
      service.organization = Organization.for_name(name, source: @source) unless service.organization&.goes_by?(name)
      service.categories = document.categories
      service.save!
      service.back_with!(document, via: "import", by: @confirmed_by)
      service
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
