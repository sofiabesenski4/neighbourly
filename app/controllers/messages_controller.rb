class MessagesController < ApplicationController
  include ChatAccess

  before_action :set_chat
  after_action :verify_authorized

  include ChatReplyRateLimit

  # Each message enqueues a ChatResponseJob, so this is the hottest path to our
  # API keys.
  limit_chat_replies only: :create

  def create
    authorize @chat, :update?
    input = params[:message]
    content = input[:content] if input.is_a?(ActionController::Parameters)
    # Browsers send a line break as two characters but count it as one.
    content = content.gsub("\r\n", "\n") if content.is_a?(String)
    if LandingQuestion.too_long?(content)
      @selected_model = input[:model].presence unless @chat.guest?
      @message = @chat.messages.build(content: content)
      @message.errors.add(:base, LandingQuestion.too_long_message("message"))
      return render_message_form(:unprocessable_content)
    end
    if @chat.guest? && (!content.is_a?(String) || content.blank?)
      redirect_to conversation_path(@chat), alert: "Enter a message of up to 2,000 characters.", status: :see_other
      return
    end
    if content.present?
      selected_model = ChatModelSelection.new(requested: input[:model], can_choose: !@chat.guest?).for_reply(@chat)
      unless selected_model
        alert = if @chat.guest?
          UNAVAILABLE
        else
          "That model is no longer available. Please choose another model."
        end
        redirect_to conversation_path(@chat), alert: alert, status: :see_other
        return
      end
      @selected_model = selected_model.id
      @chat_response = ChatResponse.enqueue!(chat: @chat, content: content, model: selected_model.id, provider: selected_model.provider)
      @user_message = @chat_response.user_message

      respond_to do |format|
        format.turbo_stream
        format.html { redirect_to conversation_path(@chat) }
      end
    end
  rescue ChatResponse::Busy => error
    @message = @chat.messages.build(content: content)
    @message.errors.add(:base, error.message)
    render_message_form(:conflict)
  end

  private

  def render_message_form(status)
    respond_to do |format|
      format.turbo_stream { render :create, status: status }
      format.html do
        set_recent_chats
        render "chats/show", status: status
      end
    end
  end

  def set_chat
    @chat = find_chat(params[:chat_id])
  end
end
