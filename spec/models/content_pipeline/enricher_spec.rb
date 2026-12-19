require "rails_helper"

# Enrichment reads a service's own details and fills in only what it left
# blank. What it fills in is a new version of the service. The row the
# service was read from is kept as it was.
RSpec.describe ContentPipeline::Enricher do
  include ActiveJob::TestHelper

  let(:source) { Source.create!(name: "Drop-in Centres", source_type: "csv", enrich_documents: true) }
  let(:document) do
    source.documents.create!(title: "Harbour Meals", content: "Program Name: Harbour Meals\nAddress: 100 Harbour St",
      external_id: "1", metadata: {"Program Name" => "Harbour Meals", "Address" => "100 Harbour St"})
  end
  let(:service) do
    backed_service(source.services, name: "Harbour Meals", document: document, enrichment_requested: true,
      description: "Hot lunches.", additional_details: {"Notes" => "Bring a bowl"},
      address_attributes: {street_address: "100 Harbour St"})
  end
  let(:answer) do
    {name: "Harbour Community Meals", description: "Harbour Meals serves free hot lunches on weekdays.", categories: ["Meals", "food banks", "Astrology"], street_address: "1 Other St", city: "Victoria",
     province: "BC", postal_code: "", hours: "Weekdays noon to 1pm", phone: "250-555-0100", email: "",
     website: "harbourmeals.org", organization: "Harbourside Society", eligibility: "Anyone",
     ages: "", languages: "English, French", intake: "Walk in", cost: "Free"}
  end
  let(:reply) { answer.to_json }
  let(:chat) { stub_model_reply { reply } }

  before do
    Category.create!(name: "Meals")
    Category.create!(name: "Food Banks")
    Category.create!(name: "Shelters")
    chat
  end

  it "marks the service enriched" do
    described_class.new(service).enrich!

    expect(service.reload.enriched_at).to be_present
  end

  it "backs the service with a new version of what it filled in, credited to whoever asked for AI" do
    asker = User.create!(email: "asker@example.com", password: "password123")
    service.update!(enrichment_requested_by: asker)

    described_class.new(service).enrich!

    link = service.reload.current_service_document
    expect(link).to have_attributes(submitted_via: "ai", submitted_by: asker)
    expect(link.document.source).to eq(Source.form_entry_source)
    expect(link.document.content).to include("Hours: Weekdays noon to 1pm", "Eligibility: Anyone")
    expect(link.document.embedding).to be_present
    expect(document.reload).to be_superseded
    expect(document.embedding).to be_nil
  end

  it "adds no version when it has nothing to fill in" do
    reply.replace({categories: []}.to_json)
    service

    expect { described_class.new(service).enrich! }.not_to change(Document, :count)
    expect(service.reload).to have_attributes(document: document, enriched_at: be_present)
  end

  describe "a sign-off" do
    let(:uploader) { User.create!(email: "uploader@example.com", password: "password123") }

    it "is renewed on the new version, still by whoever made it and how" do
      service.confirm!(by: uploader, method: "upload")

      travel_to(1.day.from_now) { described_class.new(service).enrich! }

      expect(service.reload).to have_attributes(hours: "Weekdays noon to 1pm", confirmed_by: uploader, confirmation_method: "upload")
      expect(service.confirmed_at).to be_within(1.second).of(service.enriched_at)
      expect(service.confirmed_at).to be > 12.hours.from_now
    end

    it "isn't made up for a service nobody confirmed" do
      described_class.new(service).enrich!

      expect(service.reload.confirmed_at).to be_nil
    end
  end

  # An import names a row with no program after its organization, which is
  # who runs the service, not what it is.
  it "names a service by its program when it is only named after its organization" do
    service.update!(name: "harbourside society", organization: Organization.create!(name: "Harbourside Society"))

    described_class.new(service).enrich!

    expect(service.reload.name).to eq("Harbour Community Meals")
  end

  it "keeps a name that is more than its organization's" do
    service.update!(organization: Organization.create!(name: "Harbourside Society"))

    described_class.new(service).enrich!

    expect(service.reload.name).to eq("Harbour Meals")
  end

  it "fills in only the fields the service left blank" do
    described_class.new(service).enrich!

    expect(service.reload).to have_attributes(
      name: "Harbour Meals", description: "Hot lunches.", hours: "Weekdays noon to 1pm", phone: "250-555-0100",
      email: nil, website: "https://harbourmeals.org"
    )
    expect(service.address).to have_attributes(street_address: "100 Harbour St", city: "Victoria", province: "BC", postal_code: nil)
  end

  it "names a service only when it has no name" do
    service.update_columns(name: nil)

    described_class.new(service).enrich!

    expect(service.reload.name).to eq("Harbour Community Meals")
  end

  it "writes a description when the service has none" do
    service.update!(description: nil)

    described_class.new(service).enrich!

    expect(service.reload.description).to eq("Harbour Meals serves free hot lunches on weekdays.")
    expect(service.document.content).to include("Description: Harbour Meals serves free hot lunches on weekdays.")
  end

  it "fills in facts, categories that exist and the organization the model found, when the service has none" do
    service.update!(additional_details: {"Notes" => "Bring a bowl", "Age Range" => "19+"})

    described_class.new(service).enrich!

    expect(service.reload.additional_details).to eq(
      "Notes" => "Bring a bowl", "Age Range" => "19+", "eligibility" => "Anyone",
      "languages" => "English, French", "intake" => "Walk in", "cost" => "Free"
    )
    expect(service.category_names).to eq(["Food Banks", "Meals"])
    expect(service.organization).to have_attributes(name: "Harbourside Society", source: source)
  end

  it "keeps the facts, categories and organization the service already has" do
    ours = Organization.create!(name: "Our Place Society")
    service.update!(organization: ours, additional_details: {"Gender" => "Women", "Intake Info" => "Call first"})
    service.categories = [Category.find_by!(name: "Shelters")]

    described_class.new(service).enrich!

    expect(service.reload.additional_details.keys).not_to include("eligibility", "intake")
    expect(service.category_names).to eq(["Shelters"])
    expect(service.organization).to eq(ours)
  end

  it "never rewrites the row the service was read from" do
    service

    expect { described_class.new(service).enrich! }
      .not_to(change { document.reload.attributes.slice("title", "content", "metadata") })
  end

  it "sends the service's details and the category list, constrained by a schema" do
    service.update!(organization: Organization.create!(name: "Our Place Society"))

    described_class.new(service).enrich!

    expect(chat).to have_received(:ask).with(
      %(Categories: ["Food Banks","Meals","Shelters"]\nService: {"name":"Harbour Meals","description":"Hot lunches.",) +
      %("address":{"street_address":"100 Harbour St"},"organization":"Our Place Society","additional_details":{"Notes":"Bring a bowl"}})
    )
    expect(chat).to have_received(:with_schema).with(
      hash_including(schema: hash_including(properties: hash_including("categories" => {type: "array", items: {type: "string", enum: ["Food Banks", "Meals", "Shelters"]}})))
    )
  end

  it "uses ENRICHMENT_MODEL when set" do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("ENRICHMENT_MODEL").and_return("gpt-4.1-mini")

    described_class.new(service).enrich!

    expect(RubyLLM).to have_received(:chat).with(model: "gpt-4.1-mini")
  end

  describe "its address" do
    it "queues the lookup once the service has waited for enrichment" do
      service

      expect { described_class.new(service).enrich! }.to have_enqueued_job(GeocodeAddressJob).with(service.address).once
    end

    it "builds an address when the service had none" do
      service.address.destroy!
      service.reload

      described_class.new(service).enrich!

      expect(service.reload.address).to have_attributes(street_address: "1 Other St", city: "Victoria")
    end

    it "keeps coordinates the import gave when it fills in a blank city or province" do
      service.address.update_columns(lat: 48.43, lng: -123.37)
      answer[:province] = "Alberta"

      described_class.new(service).enrich!

      expect(service.reload.address).to have_attributes(city: "Victoria", province: "Alberta", lat: 48.43, lng: -123.37)
    end

    it "doesn't look the address up again when its coordinates are known and it didn't move" do
      service.address.update_columns(lat: 48.43, lng: -123.37)
      answer.merge!(city: "", province: "")

      expect { described_class.new(service).enrich! }.not_to have_enqueued_job(GeocodeAddressJob)
    end
  end

  it "drops a website that can't be made a web address" do
    answer[:website] = "call us"

    described_class.new(service).enrich!

    expect(service.reload.website).to be_nil
  end

  it "reads JSON wrapped in a code fence, or after prose that holds braces of its own" do
    ["Here you go:\n```json\n{\"hours\": \"Noon\", \"categories\": []}\n```",
      "Fields used: {hours}. Result:\n{\"hours\": \"Noon\", \"categories\": []}\nDone {ok}."].each do |wrapped|
      service.update_columns(hours: nil, enriched_at: nil)
      reply.replace(wrapped)

      described_class.new(service.reload).enrich!

      expect(service.reload.hours).to eq("Noon")
    end
  end

  it "treats a field that isn't text as missing" do
    reply.replace({name: ["Harbour"], categories: [], hours: 12}.to_json)

    described_class.new(service).enrich!

    expect(service.reload).to have_attributes(name: "Harbour Meals", hours: nil, enriched_at: be_present)
  end

  it "names a nameless import by its row's title when the model gives no name" do
    service.update_columns(name: nil)
    answer[:name] = ""

    described_class.new(service).enrich!

    expect(service.reload.name).to eq("Harbour Meals")
  end

  it "can't use a reply that doesn't name a service added on the site with no name" do
    added = Source.form_entry_source.services.create!(enrichment_requested: true, description: "Lunches.")
    answer[:name] = ""

    expect { described_class.new(added).enrich! }.to raise_error(described_class::InvalidResponse, /no name/)
    expect(added.reload).to be_awaiting_enrichment
  end

  it "raises InvalidResponse and leaves the service alone when the reply is not JSON" do
    reply.replace("Sorry, I can't help.")

    expect { described_class.new(service).enrich! }.to raise_error(described_class::InvalidResponse)
    expect(service.reload.enriched_at).to be_nil
  end

  it "raises InvalidResponse, so it asks again, when the reply has none of the service's fields" do
    reply.replace(%(Here you go: {"note": "I couldn't find this service."}))

    expect { described_class.new(service).enrich! }.to raise_error(described_class::InvalidResponse)
    expect(service.reload.enriched_at).to be_nil
  end

  # A slow embedding service would otherwise hold up everyone else saving
  # or confirming the same service.
  it "embeds what it filled in before it holds the service" do
    service
    steps = []
    allow(ContentPipeline::Embedder).to receive(:embed) do
      steps << :embed
      Array.new(ContentPipeline::Embedder::DIMENSIONS, 0.0)
    end
    allow(service).to receive(:with_lock).and_wrap_original do |original, *args, &block|
      steps << :lock
      original.call(*args, &block)
    end

    described_class.new(service).enrich!

    expect(steps).to eq([:embed, :lock])
    expect(service.reload.document).to have_attributes(content: include("Hours: Weekdays noon to 1pm"), embedding: be_present)
  end

  it "embeds what it filled in again when the service changed while it waited" do
    service
    early = Array.new(ContentPipeline::Embedder::DIMENSIONS, 0.0)
    late = Array.new(ContentPipeline::Embedder::DIMENSIONS, 0.0).tap { |vector| vector[0] = 1.0 }
    allow(ContentPipeline::Embedder).to receive(:embed).and_return(early, late)
    allow(service).to receive(:with_lock).and_wrap_original do |original, *args, &block|
      Service.where(id: service.id).update_all(closed: true)
      original.call(*args, &block)
    end

    described_class.new(service).enrich!

    expect(service.reload.document.content).to include("Hours: Weekdays noon to 1pm", "Closed: Yes")
    expect(service.document.embedding.to_a).to eq(late)
  end

  describe "while the model is answering" do
    it "saves nothing when another run enriched the service" do
      allow(chat).to receive(:ask) do
        Service.where(id: service.id).update_all(enriched_at: 1.minute.ago, hours: "Noon")
        instance_double(RubyLLM::Message, content: reply)
      end

      expect { expect(described_class.new(service).enrich!).to be(false) }.not_to have_enqueued_job(EnrichServiceJob)
      expect(service.reload.hours).to eq("Noon")
    end

    # The answer fits the old details, so a fresh run is queued for the new ones.
    it "saves nothing, and asks again, when the service changed" do
      allow(chat).to receive(:ask) do
        Service.where(id: service.id).update_all(hours: "Daily")
        instance_double(RubyLLM::Message, content: reply)
      end
      service
      expect(ContentPipeline::Embedder).not_to receive(:embed)

      expect { expect(described_class.new(service).enrich!).to be(false) }.to have_enqueued_job(EnrichServiceJob).with(service)
      expect(service.reload).to have_attributes(hours: "Daily", enriched_at: nil)
    end

    it "gives up quietly when the service was deleted" do
      allow(chat).to receive(:ask) do
        Service.where(id: service.id).delete_all
        instance_double(RubyLLM::Message, content: reply)
      end

      expect(described_class.new(service).enrich!).to be(false)
    end
  end
end
