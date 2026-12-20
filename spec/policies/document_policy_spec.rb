require "rails_helper"

RSpec.describe DocumentPolicy do
  let(:source) { Source.form_entry_source }
  let(:record) { source.documents.create!(content: "test", title: "Test Resource") }

  include_examples "an admin-only policy", %i[index show new create edit update destroy]

  it "finds only form-source documents for an admin" do
    csv_source = Source.create!(name: "Directory", url: "https://example.com", source_type: "csv")
    csv_document = csv_source.documents.create!(content: "csv doc", external_id: "1")

    scope = described_class::Scope.new(admin, Document).resolve
    expect(scope).to include(record)
    expect(scope).not_to include(csv_document)
  end
end
