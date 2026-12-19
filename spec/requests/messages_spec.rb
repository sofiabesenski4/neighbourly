require "rails_helper"

RSpec.describe "Messages", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:owner) { User.create!(email: "owner@example.com", password: "password123", password_confirmation: "password123") }
  let(:other_user) { User.create!(email: "other@example.com", password: "password123", password_confirmation: "password123") }
  let(:chat) { owner.chats.create! }

  describe "POST /chats/:chat_id/messages" do
    context "when not signed in" do
      it "rejects the request" do
        post chat_messages_path(chat), params: {message: {content: "hello"}}

        expect(response).to redirect_to(new_user_session_path)
      end
    end

    context "as the chat owner" do
      before { sign_in owner }

      it "allows creating a message" do
        post chat_messages_path(chat), params: {message: {content: "hello"}}

        expect(response).not_to have_http_status(:unauthorized)
        expect(response).not_to redirect_to(new_user_session_path)
      end

      it "keeps a message over 2,000 characters in the form with an error instead of sending it" do
        long_message = "a" * 2001

        expect {
          post chat_messages_path(chat), params: {message: {content: long_message}}, as: :turbo_stream
        }.not_to change(Message, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Keep your message to 2,000 characters or fewer.")
        expect(Nokogiri::HTML5(response.body).at_css("textarea").text).to eq(long_message)
      end

      # Browsers count a line break as one character, but send it as two.
      it "counts a line break as one character, as the browser did" do
        post chat_messages_path(chat), params: {message: {content: "a" * 1000 + "\r\n" + "a" * 999}}

        expect(response).not_to have_http_status(:unprocessable_content)
      end

      it "shows the error on the conversation page when the form posts without Turbo" do
        expect {
          post chat_messages_path(chat), params: {message: {content: "a" * 2001}}
        }.not_to change(Message, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include("Keep your message to 2,000 characters or fewer.")
      end
    end

    context "as another user" do
      before { sign_in other_user }

      it "denies access" do
        post chat_messages_path(chat), params: {message: {content: "hello"}}

        expect(response).to have_http_status(:redirect)
        follow_redirect!
        expect(response.body).to include("You are not authorized to perform this action")
      end
    end
  end
end
