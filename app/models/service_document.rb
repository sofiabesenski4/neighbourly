# Links a service to a document that backed it. One link per service is
# current: the document its details come from now. The others are the
# versions before it, kept so there is always a record of where each detail
# came from.
class ServiceDocument < ApplicationRecord
  belongs_to :service
  belongs_to :document
  belongs_to :submitted_by, class_name: "User", optional: true
  # Who last vouched for this version. Removing their account keeps the
  # sign-off, without who made it.
  belongs_to :confirmed_by, class_name: "User", optional: true

  # How the document came in: an import, uploaded or fetched from the
  # source's URL, a form someone submitted, or what AI filled in for whoever
  # asked it to.
  SUBMITTED_VIA = %w[import form ai].freeze

  def submitted_via_wording
    {"import" => "Imported", "form" => "Submitted through a form", "ai" => "Filled in by AI"}.fetch(submitted_via)
  end

  validates :submitted_via, inclusion: {in: SUBMITTED_VIA}
  validates :confirmation_method, inclusion: {in: ->(_link) { Service::CONFIRMATION_METHODS.keys }}, allow_nil: true

  scope :current, -> { where(current: true) }

  # Records that someone vouched for this version just now, and how.
  def confirm!(by:, method:)
    update!(confirmed_at: Time.current, confirmed_by: by, confirmation_method: method)
  end
end
