require "rails_helper"

RSpec.describe DestroySourceJob do
  let(:source) { Source.create!(name: "To Delete", url: "https://example.com/delete", source_type: "html", deletion_requested_at: Time.current) }

  it "deletes the source and its documents" do
    source.documents.create!(content: "doc", external_id: "1")

    described_class.perform_now(source)

    expect(Source.exists?(source.id)).to be(false)
    expect(Document.count).to eq(0)
  end

  it "waits for an ingestion of the same source to finish" do
    expect(described_class.new(source).concurrency_key).to eq(IngestSourceJob.new(source).concurrency_key)
  end

  it "lifts the deletion mark when the deletion fails, so an admin can try again" do
    allow(source).to receive(:destroy!).and_raise(ActiveRecord::RecordNotDestroyed, "blocked")

    expect { described_class.perform_now(source) }.to raise_error(ActiveRecord::RecordNotDestroyed)
    expect(source.reload.deletion_requested_at).to be_nil
  end

  it "does nothing when the source is already gone" do
    job = described_class.new(source)
    source.destroy!

    expect { job.perform_now }.not_to raise_error
  end
end
