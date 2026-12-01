require "rails_helper"

RSpec.describe EnrichServiceJob do
  include ActiveJob::TestHelper

  let(:source) { Source.create!(name: "Drop-in Centres", source_type: "csv", enrich_documents: true) }
  let(:service) { source.services.create!(name: "Harbour Meals", enrichment_requested: true) }
  let(:enricher) { instance_double(ContentPipeline::Enricher, enrich!: true) }

  before do
    allow(ContentPipeline::Enricher).to receive(:new).and_return(enricher)
  end

  it "runs apart from chat replies, which keep a worker of their own" do
    workers = ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/queue.yml"))["production"]["workers"]
    reserved = workers.select { |worker| Array(worker["queues"]) == [ChatResponseJob.new.queue_name] }

    expect(described_class.new.queue_name).to eq("enrichment")
    expect(reserved).not_to be_empty
  end

  it "enriches the service" do
    described_class.perform_now(service)

    expect(ContentPipeline::Enricher).to have_received(:new).with(service)
    expect(enricher).to have_received(:enrich!)
  end

  it "skips a service that is already enriched" do
    service.update!(enriched_at: Time.current)

    described_class.perform_now(service)

    expect(enricher).not_to have_received(:enrich!)
  end

  it "skips a service nobody asked to enrich" do
    service.update!(enrichment_requested: false)

    described_class.perform_now(service)

    expect(enricher).not_to have_received(:enrich!)
  end

  it "runs after chat replies" do
    expect(described_class.new(service).priority).to be > ChatResponseJob.new(1, "hi").priority.to_i
  end

  it "runs one job per service at a time" do
    expect(described_class.concurrency_limit).to eq(1)
    expect(described_class.new(service).concurrency_key).to eq(described_class.new(Service.find(service.id)).concurrency_key)
  end

  it "retries later when the connection to the model times out" do
    allow(enricher).to receive(:enrich!).and_raise(Faraday::TimeoutError, "timed out")

    expect { described_class.perform_now(service) }.to have_enqueued_job(described_class).with(service)
  end

  it "tries again later when what AI filled in can't be embedded" do
    allow(enricher).to receive(:enrich!).and_raise(ActiveRecord::RecordNotSaved, "Failed to save the record")

    expect { described_class.perform_now(service) }.to have_enqueued_job(described_class).with(service)
  end

  it "asks again later when the model's reply cannot be used" do
    allow(enricher).to receive(:enrich!).and_raise(ContentPipeline::Enricher::InvalidResponse, "The model did not return JSON.")

    expect { described_class.perform_now(service) }.to have_enqueued_job(described_class).with(service)
  end

  it "looks the address up as it is once AI gives up, so the service isn't left off the map" do
    service.update!(address_attributes: {street_address: "919 Pandora Ave", city: "Victoria"})
    allow(enricher).to receive(:enrich!).and_raise(ContentPipeline::Enricher::InvalidResponse, "The model did not return JSON.")

    # Its last attempt.
    job = described_class.new(service)
    job.exception_executions = {[ContentPipeline::Enricher::InvalidResponse].to_s => 2}

    expect { job.perform_now }.to raise_error(ContentPipeline::Enricher::InvalidResponse)

    expect(GeocodeAddressJob).to have_been_enqueued.with(service.address)
  end

  it "still raises why AI gave up when the address it filled in was never saved" do
    service.build_address(street_address: "919 Pandora Ave", city: "Victoria")
    allow(enricher).to receive(:enrich!).and_raise(ContentPipeline::Enricher::InvalidResponse, "The model did not return JSON.")
    job = described_class.new(service)
    job.exception_executions = {[ContentPipeline::Enricher::InvalidResponse].to_s => 2}

    expect { job.perform_now }.to raise_error(ContentPipeline::Enricher::InvalidResponse)

    expect(GeocodeAddressJob).not_to have_been_enqueued
  end

  it "retries later when the model is rate limited" do
    allow(enricher).to receive(:enrich!).and_raise(RubyLLM::RateLimitError, "slow down")

    expect { described_class.perform_now(service) }.to have_enqueued_job(described_class).with(service)
  end
end
