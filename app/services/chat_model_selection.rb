# Which available model answers a chat. Only account holders choose a model:
# guests and questions from the landing page always get the default, so they
# cannot pick a costlier model than we offer to everyone.
class ChatModelSelection
  def initialize(requested:, can_choose:, availability: ChatModelAvailability.new)
    @requested = requested.presence if can_choose
    @availability = availability
  end

  # nil when the model is not available, for example when its provider has no key.
  def for_new_chat
    @availability.find(@requested || RubyLLM.config.default_model)
  end

  # A reply stays with the chat's model, on the provider the chat started
  # with, unless another model was asked for.
  def for_reply(chat)
    if @requested.nil? || @requested == chat.model_id
      @availability.find(chat.model_id, provider: chat.provider)
    else
      @availability.find(@requested)
    end
  end
end
