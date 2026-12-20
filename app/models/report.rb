class Report < ApplicationRecord
  belongs_to :document
  belongs_to :user, optional: true

  REASONS = ["out of date", "offensive", "false information", "unclear", "other"].freeze

  # A moderator accepts a report by removing what it reported. Accepted
  # reports are stored as "valid".
  enum :status, {pending: "pending", accepted: "valid", dismissed: "dismissed"}, validate: true

  validates :reason, presence: true, inclusion: {in: REASONS}
  # Reports sent before the limit can still be dismissed.
  validates :details, length: {maximum: 2000, message: "Keep your details to 2,000 characters or fewer."}, if: :details_changed?

  scope :most_recent, -> { order(created_at: :desc) }

  # Accepting the report and removing what it reported happen together, so
  # a report is never accepted while its service stays in chat or on
  # printouts. The moderator chose to remove it, so its service goes too,
  # whichever version was reported, until someone confirms its details
  # again. Locked, so a report another moderator handled meanwhile is left
  # as they decided. The service is locked before its document, the same
  # order as saving its form, so the two never wait on each other.
  def accept!
    document = self.document
    service = document.service

    accepted = Report.transaction do
      service&.lock!
      document.lock!
      next false unless reload.pending?

      document.reports.pending.update_all(status: Report.statuses[:accepted])
      document.update_column(:embedding, nil)
      service&.remove!
      true
    end
    # Every pending report on the document was accepted at once, this one included.
    reload if accepted
    accepted
  end

  # Locked the same way as accepting a removal, so a report another
  # moderator accepted meanwhile keeps its service's "Needs confirmation".
  def dismiss!
    document.with_lock do
      next false unless reload.pending?

      dismissed!
    end
  end

  # Accepted, and its service stays out of chat and off printouts until
  # someone confirms its details again.
  def needs_confirmation?
    accepted? && document.service&.removed? == true
  end
end
