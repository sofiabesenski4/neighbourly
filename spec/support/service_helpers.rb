# Ways to set up services the way the app leaves them.
module ServiceHelpers
  # A service backed by a document, as an import or the services form leaves
  # it. A Form Entries document counts as a form submission, any other as an
  # import.
  def backed_service(services, document:, **attributes)
    services.create!(**attributes).tap do |service|
      service.back_with!(document, via: document.source.form? ? "form" : "import")
    end
  end

  # Stands in for the model AI asks. Each question is answered with what the
  # block returns for it. Returns the stand-in, to check what it was asked.
  def stub_model_reply(&answer)
    chat = instance_double(RubyLLM::Chat)
    allow(RubyLLM).to receive(:chat).and_return(chat)
    allow(chat).to receive_messages(with_instructions: chat, with_schema: chat)
    allow(chat).to receive(:ask) { |question| instance_double(RubyLLM::Message, content: answer.call(question)) }
    chat
  end
end

RSpec.configure do |config|
  config.include ServiceHelpers
end
