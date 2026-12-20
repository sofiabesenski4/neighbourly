require "rails_helper"

RSpec.describe SourcePolicy do
  let(:record) { Source.create!(name: "Test", url: "https://example.com", source_type: "csv") }

  include_examples "an admin-only policy", %i[index show new create destroy]

  it "finds every source for an admin" do
    expect(described_class::Scope.new(admin, Source).resolve).to include(record)
  end
end
