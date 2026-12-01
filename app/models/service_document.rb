# Links a service to a document that backed it. One link per service is
# current: the document its details come from now. The others are the
# versions before it, kept so there is always a record of where each detail
# came from.
class ServiceDocument < ApplicationRecord
  belongs_to :service
  belongs_to :document
  belongs_to :submitted_by, class_name: "User", optional: true

  # How the document came in: an import, uploaded or fetched from the
  # source's URL, or a form someone submitted.
  SUBMITTED_VIA = %w[import form].freeze

  validates :submitted_via, inclusion: {in: SUBMITTED_VIA}

  scope :current, -> { where(current: true) }
end
