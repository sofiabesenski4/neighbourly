# Every reply enqueues a ChatResponseJob, so sending a message and retrying a
# failed reply draw on the same API budget. They share one scope so a person
# cannot double their allowance by alternating between the two.
module ChatReplyRateLimit
  extend ActiveSupport::Concern

  class_methods do
    # The burst limit leaves room for normal back-and-forth typing while the
    # sustained limit caps what a script can spend in an hour.
    def limit_chat_replies(only:)
      rate_limit to: 10, within: 1.minute,
        by: :chat_budget_key,
        with: -> { rate_limit_exceeded("You're sending messages faster than we can answer them. Please wait a moment.") },
        only: only, name: "burst", scope: "chat_replies"
      rate_limit to: 100, within: 1.hour,
        by: :chat_budget_key,
        with: -> { rate_limit_exceeded("You've sent a lot of messages in the past hour. Please try again later.") },
        only: only, name: "sustained", scope: "chat_replies"
    end
  end
end
