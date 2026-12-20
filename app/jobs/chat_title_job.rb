class ChatTitleJob < ApplicationJob
  discard_on ActiveRecord::RecordNotFound

  def perform(chat_id)
    ChatTitler.call(Chat.find(chat_id))
  end
end
