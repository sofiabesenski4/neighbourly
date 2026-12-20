require "rails_helper"

RSpec.describe ChatResponseJob, type: :job do
  it "hands the saved response and its attempt to the runner" do
    runner = instance_double(ChatResponseRunner, call: nil)
    allow(ChatResponseRunner).to receive(:new).with(42, attempt_token: "token").and_return(runner)

    described_class.perform_now(1, "Where are shelters?", model: "m", provider: "p", response_id: 42, attempt_token: "token")

    expect(runner).to have_received(:call)
  end
end
