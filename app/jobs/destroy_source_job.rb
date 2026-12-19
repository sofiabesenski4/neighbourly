# Deletes a source outside the web request. A large upload has thousands of
# documents and services, and each is deleted and withdrawn from search one at
# a time, which can take longer than a request may run.
class DestroySourceJob < ApplicationJob
  # Shares IngestSourceJob's slot, so a source isn't deleted while it is still
  # being ingested.
  limits_concurrency to: 1, key: ->(source) { source }, group: "source", duration: 1.hour

  # The source was already deleted.
  discard_on ActiveJob::DeserializationError

  def perform(source)
    source.destroy!
  end
end
