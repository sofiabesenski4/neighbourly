class ChatsController < ApplicationController
  include ChatAccess

  before_action :prepare_landing_question, only: :create, if: :landing_question_request?
  before_action :set_chat, only: [:show, :destroy]
  before_action :set_recent_chats, only: [:new, :show]
  after_action :verify_authorized

  # Account limits are per user. Guest limits are per IP so opening a new
  # tab does not reset the budget for starting chats.
  rate_limit to: 5, within: 1.minute,
    by: :chat_budget_key,
    with: -> { chat_start_limit_exceeded("You're starting new chats too quickly. Please wait a moment and try again.") },
    only: :create, name: "burst"
  rate_limit to: 30, within: 1.hour,
    by: :chat_budget_key,
    with: -> { chat_start_limit_exceeded("You've started a lot of chats in the past hour. Please try again later.") },
    only: :create, name: "sustained"

  def new
    @chat = Chat.new
    authorize @chat
    @selected_model = params[:model]
    @chat_models = available_chat_models if user_signed_in?
  end

  def create
    @chat = build_chat
    authorize @chat

    prompt = landing_question_request? ? @landing_question.prompt : submitted_prompt
    unless user_signed_in? || guest_chat_session.started?
      return render_start_error(prompt, "Enable JavaScript and reopen Chat to start a guest conversation.", :unprocessable_content)
    end
    unless landing_question_request?
      @selected_model = nested_param(:chat, :model) if user_signed_in?
      question = LandingQuestion.new(prompt: prompt)
      unless question.valid?
        return render_start_error(prompt, question.errors[:prompt].first, :unprocessable_content)
      end
    end

    selected_model = ChatModelSelection.new(requested: nested_param(:chat, :model),
      can_choose: user_signed_in? && !landing_question_request?).for_new_chat
    unless selected_model
      return render_start_error(prompt, UNAVAILABLE, :service_unavailable) if landing_question_request? || @chat.guest?

      return redirect_to new_chat_path, alert: "That model is unavailable. Please choose an available model.", status: :see_other
    end
    @chat.model = selected_model

    if prompt.present?
      Chat.transaction do
        @chat.save!
        ChatResponse.enqueue!(chat: @chat, content: prompt, model: selected_model.id, provider: selected_model.provider)
      end

      LandingQuestion.forget(session.delete(:landing_question_token)) if landing_question_request?
      redirect_to conversation_path(@chat), notice: "Chat was successfully created.", status: :see_other
    end
  rescue ActiveRecord::RecordInvalid
    raise unless landing_question_request? || @chat.guest?

    render_start_error(prompt, "We couldn't start your chat. Please try again.", :unprocessable_content)
  end

  def show
    authorize @chat
    ChatResponseRecovery.call(@chat)
    @message = @chat.messages.build
  end

  def destroy
    authorize @chat
    @chat.destroy!

    if params[:from] == "workspace"
      @current_chat = policy_scope(Chat).find_by(id: params[:current_chat_id])
      if @current_chat || params[:current_chat_id].blank?
        respond_to do |format|
          format.turbo_stream
          format.html do
            redirect_to @current_chat ? conversation_path(@current_chat) : new_chat_path,
              notice: "Chat was successfully destroyed.", status: :see_other
          end
        end
        return
      end
    end

    redirect_to new_chat_path, notice: "Chat was successfully destroyed.", status: :see_other
  end

  private

  def landing_question_request?
    params[:entrypoint] == "landing"
  end

  def prepare_landing_question
    @landing_question = LandingQuestion.new(prompt: submitted_prompt)
    unless @landing_question.valid?
      render "pages/home", status: :unprocessable_content
      return
    end
    return unless user_signed_in?

    # A draft helps on retry, but chat creation does not depend on the cache.
    token = @landing_question.remember(session.delete(:landing_question_token))
    session[:landing_question_token] = token if token
  end

  def build_chat
    return current_user.chats.build if user_signed_in?

    Chat.new(guest_session_digest: guest_chat_session.digest)
  end

  def submitted_prompt
    input = params[:chat]
    prompt = input[:prompt] if input.is_a?(ActionController::Parameters)
    # Browsers send a line break as two characters but count it as one.
    prompt.gsub("\r\n", "\n") if prompt.is_a?(String)
  end

  def render_landing_error(message, status:)
    @landing_question.errors.add(:base, message)
    render "pages/home", status: status
  end

  # A landing page question goes back to the home page, everything else to the new chat form.
  def render_start_error(prompt, message, status)
    if landing_question_request?
      render_landing_error(message, status: status)
    else
      render_guest_start_error(prompt, message, status)
    end
  end

  def render_guest_start_error(prompt, message, status)
    @guest_prompt = prompt
    @chat.errors.add(:base, message)
    set_recent_chats
    render :new, status: status
  end

  def chat_start_limit_exceeded(message)
    return rate_limit_exceeded(message) if user_signed_in?

    @chat = Chat.new unless landing_question_request?
    render_start_error(submitted_prompt, message, :too_many_requests)
  end

  def set_chat
    @chat = find_chat(params[:id])
  end
end
