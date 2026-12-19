# Ingests a Source's uploaded file outside the web request, since embedding
# every row can take longer than a request may run. The upload is held on the
# source until it is ingested, so any worker process can read it and a failed
# run can be retried.
class IngestSourceJob < ApplicationJob
  # Two runs for one source would write the same documents at once, and the
  # loser's unique-index error would mark the source failed mid-ingestion.
  # Solid Queue holds a second run until the first finishes.
  # DestroySourceJob shares the slot, so a source isn't deleted mid-ingestion.
  limits_concurrency to: 1, key: ->(source, *) { source }, group: "source", duration: 1.hour

  # A blip at the AI or embedding provider partway through a large upload
  # would otherwise leave it failed with no way to start it again. Rows
  # already saved are skipped on the next run, so trying again is cheap.
  # A row that couldn't be embedded is not saved, which is the same blip.
  retry_on RubyLLM::RateLimitError, RubyLLM::OverloadedError, RubyLLM::ServerError, RubyLLM::ServiceUnavailableError,
    Faraday::TimeoutError, Faraday::ConnectionFailed, ActiveRecord::RecordNotSaved,
    wait: :polynomially_longer, attempts: 5

  # The source was deleted before its upload was ingested.
  discard_on ActiveJob::DeserializationError

  # uploaded_by confirms the services the upload brings in.
  def perform(source, uploaded_by = nil)
    return if source.upload_content.nil? || source.deleting?

    source.update!(ingestion_status: :ingesting, ingestion_error: nil)
    ContentPipeline::Ingester.new(source, confirmed_by: uploaded_by).ingest(source.upload_content)
    source.update!(ingestion_status: :succeeded, upload_content: nil)
  rescue => e
    # Reload first: a document that failed to save is still in the in-memory
    # association, and saving the source would validate it again. The source
    # may have been deleted mid-run, which leaves nothing to mark.
    source.reload.update!(ingestion_status: :failed, ingestion_error: failure_message(e)) if Source.exists?(source.id)
    raise
  end

  private

  # A document that fails to save raises a generic "Failed to save the record".
  # Its validation errors say why, such as the embedding service being down.
  def failure_message(error)
    errors = error.try(:record)&.errors
    errors.present? ? errors.full_messages.to_sentence : error.message
  end
end
