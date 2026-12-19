require "rails_helper"

# Jobs are only queued here, never run, so no lookup happens. What the job does
# is in geocode_address_job_spec.rb.
RSpec.describe Service, type: :model do
  let(:source) { Source.create!(name: "Directory", source_type: "csv") }

  def service(document: nil, **attributes)
    return source.services.create!(name: "Community lunch", **attributes) unless document

    backed_service(source.services, name: "Community lunch", document: document, **attributes)
  end

  describe "confirming its details" do
    let(:checker) { User.create!(email: "checker@example.com", password: "password123") }
    let(:row) { source.documents.create!(title: "Row 1", content: "Name: Community lunch") }

    it "records when, who and how on its current version, and says so in a line" do
      listing = service(document: row)
      expect(listing.confirmation).to be_nil

      travel_to Time.zone.parse("2026-11-20 10:00") do
        listing.confirm!(by: checker, method: "website")
      end

      expect(listing.reload).to have_attributes(confirmed_by: checker, confirmation_method: "website")
      expect(listing.current_service_document.confirmation_method).to eq("website")
      expect(listing.confirmation).to eq("Nov 20, 2026 from its website")
    end

    it "accepts only the known ways of checking" do
      expect { service(document: row).confirm!(by: checker, method: "rumour") }.to raise_error(ActiveRecord::RecordInvalid)
    end

    # A sign-off vouches for one version of the details. Nobody has checked the next one.
    it "starts a new version unconfirmed, keeping each sign-off on the version it vouched for" do
      listing = service(document: row)
      listing.confirm!(by: checker, method: "phone")

      listing.back_with!(source.documents.create!(title: "Row 1", content: "Name: Community lunch
Phone: 250-555-0199"), via: "import")

      expect(listing.reload.confirmation).to be_nil
      expect(listing.service_documents.first).to have_attributes(confirmed_by: checker, confirmation_method: "phone")
    end

    it "keeps the sign-off when the account that made it is removed" do
      listing = service(document: row)
      listing.confirm!(by: checker, method: "phone")

      checker.destroy!

      expect(listing.reload).to have_attributes(confirmed_by: nil, confirmation_method: "phone")
    end
  end

  describe "waiting for AI" do
    it "may have no name yet, since AI names it" do
      waiting = source.services.create!(enrichment_requested: true)

      expect(waiting).to be_awaiting_enrichment
      expect(waiting.display_name).to eq("Unnamed service")
      expect { waiting.update!(enriched_at: Time.current) }.to raise_error(ActiveRecord::RecordInvalid, /Name can't be blank/)
    end

    it "waits once a source that uses AI brings it in, until AI has filled it in" do
      listing = service(enrichment_requested: true)
      expect(listing).to be_awaiting_enrichment

      listing.update!(enriched_at: Time.current)
      expect(listing).not_to be_awaiting_enrichment
    end

    it "waits again when someone asks for it again, on their behalf" do
      listing = service(enrichment_requested: true, enriched_at: 1.day.ago)
      asker = User.create!(email: "asker@example.com", password: "password123")

      listing.request_enrichment(by: asker)

      expect(listing).to have_attributes(awaiting_enrichment?: true, enrichment_requested_by: asker)
    end

    it "isn't waiting when nobody asked" do
      expect(service).not_to be_awaiting_enrichment
    end
  end

  describe "its documents" do
    let(:row) { source.documents.create!(title: "Row 1", content: "Name: Community lunch") }

    # A paper trail: every version is kept, but only the current one is searched.
    it "is backed by its first document, then by each newer one, keeping the old ones out of search" do
      created = service(document: row)
      expect(created.service_documents.sole).to have_attributes(document: row, current: true, submitted_via: "import")
      newer = source.documents.create!(title: "Row 1", content: "Name: Community lunch\nHours: Noon")
      uploader = User.create!(email: "uploader@example.com", password: "password123")

      created.back_with!(newer, via: "import", by: uploader)
      expect { created.back_with!(newer, via: "import") }.not_to change(ServiceDocument, :count)

      expect(created.documents).to eq([row, newer])
      expect(created.service_documents.first).to have_attributes(current: false, superseded_at: be_present)
      expect(created.service_documents.last).to have_attributes(document: newer, current: true, submitted_by: uploader)
      expect(row.reload).to be_superseded
      expect(row.embedding).to be_nil
      expect(newer.reload.embedding).to be_present
    end

    # Its documents stay as a record, but chat can't find a deleted service through them.
    it "takes its documents out of search when it is deleted" do
      created = service(document: row)

      created.destroy!

      expect(row.reload.embedding).to be_nil
    end

    it "waits for a version being saved before taking its documents out of search" do
      created = service(document: row)
      expect(created).to receive(:lock!).ordered.and_call_original
      expect(Document).to receive(:where).ordered.and_call_original

      created.destroy!
    end

    # A moderator removed it, so nothing it says can be found until it is confirmed again.
    it "takes its current document out of search when it is removed, and keeps a re-import's version out too" do
      created = service(document: row)

      created.remove!

      expect(created).to be_removed
      expect(Service.visible).not_to include(created)
      expect(row.reload.embedding).to be_nil

      newer = source.documents.create!(title: "Row 1", content: "Name: Community lunch\nHours: Noon")
      created.back_with!(newer, via: "import")
      expect(newer.reload.embedding).to be_nil
    end

    # Its organization is its own field, so an imported second column naming
    # one doesn't come back once someone clears it.
    it "names no organization in what its documents say once its organization is cleared" do
      created = service(additional_details: {"Offered by" => "Old Society"})

      expect(created.snapshot_text).not_to include("Old Society")
    end

    it "names no organization from a column that only reads like its own field" do
      created = service(additional_details: {"offered_by_id" => "Old Society"})

      expect(created.snapshot_text).not_to include("Old Society")
    end

    # A slow embedding service would otherwise hold up everyone else saving
    # or confirming the same service.
    it "embeds a submitted version before it holds the service" do
      created = service(document: row)
      steps = []
      allow(ContentPipeline::Embedder).to receive(:embed) do
        steps << :embed
        Array.new(ContentPipeline::Embedder::DIMENSIONS, 0.0)
      end
      allow(created).to receive(:lock!).and_wrap_original do |original, *args|
        steps << :lock
        original.call(*args)
      end

      expect(created.submit({hours: "Noon"}, by: nil)).to be(true)

      expect(steps).to eq([:embed, :lock])
      expect(created.reload.document).to have_attributes(content: include("Hours: Noon"), embedding: be_present)
    end

    it "embeds a submitted version again when the service changed while it waited" do
      created = service(document: row)
      early = Array.new(ContentPipeline::Embedder::DIMENSIONS, 0.0)
      late = Array.new(ContentPipeline::Embedder::DIMENSIONS, 0.0).tap { |vector| vector[0] = 1.0 }
      allow(ContentPipeline::Embedder).to receive(:embed).and_return(early, late)
      allow(created).to receive(:lock!).and_wrap_original do |original, *args|
        Service.where(id: created.id).update_all(phone: "250-555-0100")
        original.call(*args)
      end

      created.submit({hours: "Noon"}, by: nil)

      expect(created.reload.document.content).to include("Phone: 250-555-0100", "Hours: Noon")
      expect(created.document.embedding.to_a).to eq(late)
    end

    it "doesn't embed details it will refuse" do
      created = service(document: row)
      expect(ContentPipeline::Embedder).not_to receive(:embed)

      expect(created.submit({name: ""}, by: nil)).to be(false)
      expect(created.errors[:name]).to be_present
    end

    it "saves the version when the embedding service can't be reached ahead of time" do
      created = service(document: row)
      vector = Array.new(ContentPipeline::Embedder::DIMENSIONS, 0.0)
      calls = 0
      allow(ContentPipeline::Embedder).to receive(:embed) do
        calls += 1
        raise Faraday::ConnectionFailed, "down" if calls == 1

        vector
      end

      expect(created.submit({hours: "Noon"}, by: nil)).to be(true)
      expect(created.reload.document).to have_attributes(content: include("Hours: Noon"), embedding: be_present)
    end

    it "outlives its documents" do
      created = service(document: row)

      row.destroy!

      expect(created.reload.document).to be_nil
    end
  end

  it "is removed with its source" do
    service

    expect { source.destroy! }.to change(Service, :count).by(-1)
  end

  describe "its address" do
    it "keeps where it is, coordinates included, on its address rather than on itself" do
      created = service(address_attributes: {street_address: "919 Pandora Ave", city: "Victoria", lat: 48.42, lng: -123.35})

      expect(created.reload.address).to have_attributes(street_address: "919 Pandora Ave", city: "Victoria", addressable: created)
      expect(created.coordinates).to eq(GeoPoint.new(lat: 48.42, lng: -123.35))
      expect(Service.column_names).not_to include("lat", "lng", "city")
    end

    it "queues a lookup for its address" do
      expect { service(address_attributes: {street_address: "919 Pandora Ave", city: "Victoria"}) }
        .to have_enqueued_job(GeocodeAddressJob)
    end

    it "adds no address for blank location fields" do
      expect(service(address_attributes: {street_address: "", city: ""}).address).to be_nil
    end

    it "is cleared, not ignored, when its fields are blanked" do
      created = service(address_attributes: {street_address: "919 Pandora Ave"})

      created.update!(address_attributes: {id: created.address.id, street_address: ""})

      expect(created.reload.address.street_address).to be_nil
    end

    it "waits for enrichment while the service is waiting for it" do
      expect { service(enrichment_requested: true, address_attributes: {street_address: "919 Pandora Ave"}) }
        .not_to have_enqueued_job(GeocodeAddressJob)
    end

    it "is removed with the service" do
      created = service(address_attributes: {street_address: "919 Pandora Ave"})

      expect { created.destroy! }.to change(Address, :count).by(-1)
    end
  end

  # ResourceCard and ResourceAttributes both find details this way.
  it "gives its details by header, however it was written, keeping the first that says something" do
    service = described_class.new(additional_details: {"Intake_Info" => "Call first", "INTAKE INFO" => "Walk in", "Ages" => nil, "ages" => "19+"})

    expect(service.details_by_header).to eq("intake info" => "Call first", "ages" => "19+")
  end
end
