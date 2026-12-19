require "rails_helper"

RSpec.describe Message, type: :model do
  let(:user) { User.create!(email: "message@example.com", password: "password123") }
  let(:chat) { user.chats.create! }

  it "keeps what a person writes to 2,000 characters" do
    expect(chat.messages.build(role: "user", content: "a" * 2000)).to be_valid
    expect(chat.messages.build(role: "user", content: "a" * 2001)).not_to be_valid
  end

  it "lets the assistant answer at any length" do
    expect(chat.messages.build(role: "assistant", content: "a" * 2001)).to be_valid
  end
end
