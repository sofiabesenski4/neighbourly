require "rails_helper"

RSpec.describe ChatTitleJob, type: :job do
  let(:user) { User.create!(email: "titlejob@example.com", password: "password123") }
  let(:chat) { user.chats.create! }

  before { allow(ChatTitler).to receive(:call) }

  it "names the conversation" do
    described_class.perform_now(chat.id)

    expect(ChatTitler).to have_received(:call).with(chat)
  end

  it "discards work for a deleted conversation" do
    chat_id = chat.id
    chat.destroy!

    expect { described_class.perform_now(chat_id) }.not_to raise_error
    expect(ChatTitler).not_to have_received(:call)
  end
end
