require "rails_helper"

RSpec.describe ReportPolicy do
  let(:source) { Source.create!(name: "Test", url: "https://example.com", source_type: "csv") }
  let(:document) { source.documents.create!(content: "test", title: "Test", external_id: "1") }
  let(:record) { Report.create!(document: document, user: regular_user, reason: "out of date") }

  include_examples "an admin-only policy", %i[index update]

  it "lets anyone report a document, signed in or not" do
    [admin, regular_user, nil].each do |user|
      expect(described_class.new(user, record)).to be_create
    end
  end

  it "finds every report for an admin" do
    expect(described_class::Scope.new(admin, Report).resolve).to include(record)
  end
end
