class SourcesController < ApplicationController
  before_action :authenticate_user!
  after_action :verify_authorized

  def index
    authorize Source
    @sources = policy_scope(Source).where.not(source_type: "form").order(created_at: :desc)
  end

  def show
    @source = Source.find(params[:id])
    authorize @source
    @documents = @source.documents.includes(:service).order(title: :asc)
  end

  def new
    authorize Source
    @source = Source.new
  end

  def create
    authorize Source
    @source = Source.new(source_params.except(:file))

    file = source_params[:file]
    unless file.respond_to?(:original_filename)
      @source.errors.add(:file, "must be provided")
      render :new, status: :unprocessable_entity and return
    end

    unless valid_file_type?(file, @source.source_type)
      @source.errors.add(:file, "must be an .html file for HTML imports, or a .csv file for CSV imports")
      render :new, status: :unprocessable_entity and return
    end

    raw_content = file.read
    # Parsing is quick next to embedding, so a malformed file is caught here
    # and shown on the form instead of failing later in the background.
    ContentPipeline::Ingester.new(@source).parse(raw_content)

    @source.assign_attributes(upload_content: raw_content, ingestion_status: :pending)
    if @source.save
      if enqueue_ingestion(@source)
        redirect_to @source, notice: "Import '#{@source.name}' created. Its documents are being ingested in the background."
      else
        redirect_to @source, alert: "Import '#{@source.name}' was created, but its ingestion could not be started."
      end
    else
      render :new, status: :unprocessable_entity
    end
  rescue ContentPipeline::Parsers::ParseError => e
    @source.errors.add(:file, e.message)
    render :new, status: :unprocessable_entity
  end

  def destroy
    @source = Source.find(params[:id])
    authorize @source
    # Every service added through the form is backed by a document in Form
    # Entries, so deleting it would delete them all.
    if @source.form?
      redirect_to @source, alert: "Form Entries holds the documents behind services added through the form, so it can't be deleted."
      return
    end

    # A large import takes longer to delete than a request may run. The row is
    # locked so two clicks can't both claim the deletion.
    claimed = @source.with_lock do
      next false if @source.deleting?

      @source.update!(deletion_requested_at: Time.current)
    end
    unless claimed
      redirect_to sources_path, notice: "Import '#{@source.name}' is already being deleted.", status: :see_other
      return
    end

    if enqueue_deletion(@source)
      redirect_to sources_path, notice: "Import '#{@source.name}' is being deleted.", status: :see_other
    else
      redirect_to @source, alert: "Import '#{@source.name}' could not be deleted. Try again.", status: :see_other
    end
  end

  private

  # A source whose job was never queued would wait forever, so record the
  # failure where the admin can see it. The upload is kept for a retry. The
  # admin uploading it confirms the services it brings in.
  def enqueue_ingestion(source)
    return true if IngestSourceJob.perform_later(source, current_user)

    source.update!(ingestion_status: :failed, ingestion_error: "Ingestion could not be queued.")
    false
  rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError => e
    Rails.error.report(e, context: {source_id: source.id})
    source.update!(ingestion_status: :failed, ingestion_error: "Ingestion could not be queued: #{e.message}")
    false
  end

  # A source whose deletion was never queued would stay marked forever, so the
  # mark is lifted and the admin can try again.
  def enqueue_deletion(source)
    return true if DestroySourceJob.perform_later(source)

    source.update!(deletion_requested_at: nil)
    false
  rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError => e
    Rails.error.report(e, context: {source_id: source.id})
    source.update!(deletion_requested_at: nil)
    false
  end

  def source_params
    params.expect(source: [:name, :url, :source_type, :enrich_documents, :file])
  end

  def valid_file_type?(file, source_type)
    extension = File.extname(file.original_filename).downcase
    case source_type
    when "html" then extension.in?([".html", ".htm"])
    when "csv" then extension == ".csv"
    else false
    end
  end
end
