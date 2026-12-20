class ChatResponseJob < ApplicationJob
  discard_on ActiveRecord::RecordNotFound

  # The chat and question arguments stay in the signature so the queue shows
  # what each job is answering. The saved ChatResponse is what the runner reads.
  def perform(_chat_id, _content, response_id:, attempt_token: nil, **)
    ChatResponseRunner.new(response_id, attempt_token: attempt_token).call
  end
end
