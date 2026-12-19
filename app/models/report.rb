class Report < ApplicationRecord
  belongs_to :document
  belongs_to :user, optional: true

  REASONS = ["out of date", "offensive", "false information", "unclear", "other"].freeze
  STATUSES = %w[pending valid dismissed].freeze

  validates :reason, presence: true, inclusion: {in: REASONS}
  validates :status, presence: true, inclusion: {in: STATUSES}
  # Reports sent before the limit can still be dismissed.
  validates :details, length: {maximum: 2000, message: "Keep your details to 2,000 characters or fewer."}, if: :details_changed?

  scope :pending, -> { where(status: "pending") }
  scope :most_recent, -> { order(created_at: :desc) }

  def pending?
    status == "pending"
  end

  def valid_report?
    status == "valid"
  end

  def dismissed?
    status == "dismissed"
  end
end
