require "rails_helper"

RSpec.describe Report, type: :model do
  let(:user) { User.create!(email: "user@example.com", password: "password123") }
  let(:source) { Source.create!(name: "Test", url: "https://example.com", source_type: "csv") }
  let(:document) {
    source.documents.create!(content: "test content", title: "Test Doc", external_id: "1")
  }

  def build_report(**overrides)
    Report.new({document: document, user: user, reason: "out of date"}.merge(overrides))
  end

  describe "validations" do
    it "is valid with required attributes" do
      expect(build_report).to be_valid
    end

    it "requires a reason" do
      expect(build_report(reason: nil)).not_to be_valid
    end

    it "requires reason to be in the allowed list" do
      Report::REASONS.each do |reason|
        expect(build_report(reason: reason)).to be_valid
      end
      expect(build_report(reason: "spam")).not_to be_valid
    end

    it "requires a status in the allowed list" do
      Report.statuses.each_value do |status|
        expect(build_report(status: status)).to be_valid
      end
      expect(build_report(status: "archived")).not_to be_valid
    end

    it "allows details up to 2,000 characters" do
      expect(build_report(details: "a" * 2000)).to be_valid
      expect(build_report(details: "a" * 2001)).not_to be_valid
    end

    it "lets a report sent before the limit be dismissed" do
      report = build_report.tap(&:save!)
      report.update_column(:details, "a" * 2001)

      expect(report.reload.update(status: "dismissed")).to be(true)
    end

    it "defaults status to pending" do
      report = Report.new
      expect(report).to be_pending
    end
  end

  describe "associations" do
    it "belongs to a document" do
      report = build_report
      report.save!
      expect(report.document).to eq(document)
    end

    it "optionally belongs to a user" do
      report = build_report
      report.save!
      expect(report.user).to eq(user)
    end

    it "is valid without a user" do
      report = build_report(user: nil)
      expect(report).to be_valid
    end

    it "is destroyed when its document is destroyed" do
      report = build_report
      report.save!
      expect { document.destroy! }.to change(Report, :count).by(-1)
    end

    it "stays in the moderation queue, without a reporter, when its user is destroyed" do
      report = build_report
      report.save!
      expect { user.destroy! }.not_to change(Report, :count)
      expect(report.reload.user).to be_nil
    end

    it "loses its reporter when the user row is deleted outside Rails" do
      report = build_report
      report.save!
      user.delete
      expect(report.reload.user_id).to be_nil
    end
  end

  describe "scopes" do
    it ".pending returns only pending reports" do
      pending_report = Report.create!(document: document, user: user, reason: "out of date")
      dismissed_report = Report.create!(document: document, user: user, reason: "offensive", status: "dismissed")

      expect(Report.pending).to include(pending_report)
      expect(Report.pending).not_to include(dismissed_report)
    end

    it ".most_recent orders by created_at descending" do
      old_report = Report.create!(document: document, user: user, reason: "out of date")
      new_report = Report.create!(document: document, user: user, reason: "offensive")

      expect(Report.most_recent.first).to eq(new_report)
      expect(Report.most_recent.last).to eq(old_report)
    end
  end

  it "stores an accepted report as valid" do
    report = build_report(status: "accepted").tap(&:save!)

    expect(report.read_attribute_before_type_cast(:status)).to eq("valid")
    expect(Report.find_by(status: "valid")).to be_accepted
  end

  describe "#accept!" do
    let(:report) { build_report.tap(&:save!) }

    it "accepts every pending report on the document and takes it out of search" do
      other = build_report(reason: "offensive").tap(&:save!)
      dismissed = build_report(reason: "unclear", status: "dismissed").tap(&:save!)

      expect(report.accept!).to be(true)

      expect([report.reload, other.reload]).to all(be_accepted)
      expect(dismissed.reload).to be_dismissed
      expect(document.reload.embedding).to be_nil
    end

    it "removes the service the document backs, whichever version was reported" do
      service = backed_service(source.services, name: "Test Doc", document: document)
      newer = source.documents.create!(title: "Test Doc", content: "Test Doc\nHours: Noon")
      service.back_with!(newer, via: "import")

      report.accept!

      expect(service.reload).to be_removed
      expect(newer.reload.embedding).to be_nil
      expect(report).to be_needs_confirmation
    end

    it "accepts nothing, and removes nothing, when the report was already handled" do
      service = backed_service(source.services, name: "Test Doc", document: document)
      report.update!(status: "dismissed")

      expect(report.accept!).to be(false)
      expect(report.reload).to be_dismissed
      expect(service.reload).not_to be_removed
    end

    it "accepts nothing when the service can't be removed" do
      service = backed_service(source.services, name: "Test Doc", document: document)
      allow_any_instance_of(Service).to receive(:remove!).and_raise(ActiveRecord::RecordInvalid)

      expect { report.accept! }.to raise_error(ActiveRecord::RecordInvalid)
      expect(report.reload).to be_pending
      expect(document.reload.embedding).not_to be_nil
      expect(service.reload).not_to be_removed
    end
  end

  describe "#dismiss!" do
    let(:report) { build_report.tap(&:save!) }

    it "dismisses a pending report and leaves its service alone" do
      service = backed_service(source.services, name: "Test Doc", document: document)

      expect(report.dismiss!).to be(true)
      expect(report.reload).to be_dismissed
      expect(service.reload).not_to be_removed
    end

    it "leaves a report another moderator accepted meanwhile as they decided" do
      report.update!(status: "accepted")

      expect(report.dismiss!).to be(false)
      expect(report.reload).to be_accepted
    end
  end

  describe "#needs_confirmation?" do
    it "is only while an accepted report's service stays removed" do
      service = backed_service(source.services, name: "Test Doc", document: document)
      report = build_report(status: "accepted")
      expect(report).not_to be_needs_confirmation

      service.update!(removed_at: Time.current)
      report.document.reload
      expect(report).to be_needs_confirmation
      expect(build_report).not_to be_needs_confirmation
    end
  end
end
