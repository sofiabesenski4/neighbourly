# One thing people can go to for help, like a meal program or a shelter, and
# how to reach it. It is offered by an organization when the data says which.
#
# Details with no column of their own, such as eligibility, languages or
# intake steps, are kept in `additional_details`, so nothing a source gives is lost.
#
# A service is backed by the documents its details came from: imported rows,
# form entries, and what AI filled in when someone asked it to. The current one is what the service says now. The ones
# before it are kept, so there is always a record of where a detail came from.
#
# Printouts and their map list services. Chat searches the rows, and gives
# each matched row's service by name and with its current details.
class Service < ApplicationRecord
  include HasWebsite

  belongs_to :organization, optional: true
  belongs_to :source
  # Whoever asked AI to fill it in, credited with the version AI writes.
  belongs_to :enrichment_requested_by, class_name: "User", optional: true
  has_and_belongs_to_many :categories, -> { order(:name) }
  # Declared first, so a deleted service's documents leave search before
  # their links to it are gone.
  before_destroy :withdraw_documents_from_search
  has_many :service_documents, -> { order(:id) }, dependent: :delete_all, inverse_of: :service
  has_many :documents, through: :service_documents
  has_one :current_service_document, -> { where(current: true) }, class_name: "ServiceDocument", inverse_of: :service
  # The document its details come from now.
  has_one :document, through: :current_service_document
  # Where it is, coordinates included, lives on its address.
  has_one :address, as: :addressable, dependent: :destroy, autosave: true
  # Blank location fields add no address, but can clear one already there.
  accepts_nested_attributes_for :address,
    reject_if: ->(fields) { fields["id"].blank? && fields.except("id").values.all?(&:blank?) }

  normalizes :name, with: ->(name) { name.squish.presence }
  normalizes :description, :hours, :phone, :email, :website, with: ->(value) { value.strip.presence }
  normalizes :additional_details, with: ->(details) { details || {} }, apply_to_nil: true

  # How someone can confirm a service's details, and how printouts word it.
  CONFIRMATION_METHODS = {
    "phone" => "by phone",
    "website" => "from its website",
    "in_person" => "in person",
    "email" => "by email",
    "upload" => "from an upload",
    "form" => "through the services form"
  }.freeze
  # The ways someone can choose on a service's page. Submitting an upload or
  # the services form signs off what was submitted on its own.
  CHECKING_METHODS = CONFIRMATION_METHODS.except("upload", "form").freeze

  # Additional details that printouts, questionnaires and AI all look for,
  # each with the headers a source might save it under, best first.
  DETAIL_HEADERS = {
    "eligibility" => ["gender", "eligibility"],
    "ages" => ["age range", "ages", "age"],
    "languages" => ["languages", "language", "language services"],
    "intake" => ["intake", "intake info"]
  }.freeze

  # AI may still name an imported service whose row had no name.
  validates :name, presence: true, unless: :awaiting_enrichment?

  # A sign-off vouches for one version of the details, so it lives on the
  # link to that version's document. A new version starts unconfirmed,
  # unless whoever submitted it signs it off.
  delegate :confirmed_at, :confirmed_by, :confirmation_method, to: :current_service_document, allow_nil: true
  validate :additional_details_is_an_object

  scope :alphabetical, -> { order(Arel.sql("LOWER(services.name)"), :id) }
  scope :in_categories, ->(category_ids) {
    where(id: Service.joins(:categories).where(categories: {id: category_ids}).select(:id))
  }
  # What printouts and chat may show. A closed service is left out, and so is
  # one a moderator removed after a report.
  scope :visible, -> { where(closed: false, removed_at: nil) }

  # The columns the services table sorts by. Blank values go last either way.
  SORTS = {
    "name" => "LOWER(services.name)",
    "organization" => "LOWER(organizations.name)",
    "city" => "LOWER(addresses.city)",
    "updated" => "services.updated_at",
    "confirmed" => "service_documents.confirmed_at"
  }.freeze

  # Sorted by one of SORTS, then by name. Anything unknown sorts by name.
  def self.sorted_by(column, direction)
    expression = SORTS.fetch(column.to_s, SORTS["name"])
    direction = (direction.to_s == "desc") ? "DESC" : "ASC"
    left_joins(:organization, :address, :current_service_document)
      .order(Arel.sql("#{expression} #{direction} NULLS LAST"), Arel.sql("LOWER(services.name)"), :id)
  end

  # Records that someone checked its current details just now, and how.
  # version is the document they checked. When another version replaced it
  # meanwhile, nothing is signed off, and false is returned.
  def confirm!(by:, method:, version: nil)
    with_lock do
      link = current_service_document
      next false if link.nil? || (version && link.document_id != version.to_i)

      link.confirm!(by: by, method: method)
    end
  end

  # When and how it was last confirmed, like "Nov 20, 2026 by phone", or nil
  # when nobody has confirmed it.
  def confirmation
    return unless confirmed_at

    [confirmed_at.strftime("%b %-d, %Y"), CONFIRMATION_METHODS[confirmation_method]].compact.join(" ")
  end

  def category_names
    categories.map(&:name)
  end

  # Makes this document the one the service's details come from now. The
  # document it replaces is kept, but taken out of search, so chat never
  # finds two versions of the service. by is who submitted it.
  def back_with!(document, via:, by: nil)
    transaction do
      current = service_documents.lock.find_by(current: true)
      next current if current&.document_id == document.id

      if current
        current.update!(current: false, superseded_at: Time.current)
        current.document.update_column(:embedding, nil)
      end
      # A removed service stays out of search until someone confirms it.
      document.update_column(:embedding, nil) if removed?
      service_documents.create!(document: document, current: true, submitted_via: via, submitted_by: by)
    end.tap do
      association(:current_service_document).reset
      association(:document).reset
    end
  end

  # Saves details submitted through the services form. A submission that
  # changes what the service says becomes a new version of it, a record of
  # who said what. Submitting the details it already has adds no version,
  # so it stays the same and is searched the same. Either way, whoever
  # submitted it signs off what it says. A service a moderator removed comes
  # back with a new version of what was submitted, changed or not, since its
  # old one was taken out of search. With enrich, AI is asked to fill in
  # what was left blank, on behalf of whoever submitted it. Returns false,
  # with errors, when the details or the version can't be saved.
  def submit(attributes, by:, enrich: false)
    embedded = embed_ahead { assign_attributes(attributes) } if persisted?
    transaction do
      # Locking reloads the service, so a change saved since the form was
      # loaded, such as AI's, is what this submission is compared with.
      lock! if persisted?
      before = snapshot_text if persisted?
      assign_attributes(attributes)
      request_enrichment(by: by) if enrich
      restoring = removed?
      self.removed_at = nil
      save!
      add_version!(via: "form", by: by, embedded: embedded) if snapshot_text != before || document.nil? || restoring
      confirm!(by: by, method: "form") if by
      true
    end
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => e
    errors.merge!(e.record.errors) unless e.record == self
    false
  end

  # Writes what the service says now as a document in Form Entries, and
  # makes it the current version, credited to by. embedded is what
  # embed_ahead gave, used when the service still says the same.
  #
  # With keep_confirmation, a sign-off on the version it replaces carries
  # over, still by whoever made it and how. confirmed_at renews it as of
  # then, otherwise it keeps its own time.
  def add_version!(via:, by: nil, embedded: nil, keep_confirmation: false, confirmed_at: nil)
    previous = current_service_document if keep_confirmation
    text = snapshot_text
    embedding = embedded&.last if embedded&.first == text
    version = Source.form_entry_source.documents.create!(title: name, content: text, category_names: category_names, embedding: embedding)
    link = back_with!(version, via: via, by: by)
    if previous&.confirmed_at
      link.update!(confirmed_at: confirmed_at || previous.confirmed_at, confirmed_by_id: previous.confirmed_by_id,
        confirmation_method: previous.confirmation_method)
    end
    link
  end

  # What the service would say once the block's change is made, and its
  # embedding, as [text, embedding]. Worked out before the service is locked,
  # so a slow embedding service keeps nobody else waiting. Nothing the block
  # changes is kept. Nil when the change needs no new version or won't save,
  # or when the embedding service fails, so the version embeds itself as it
  # is saved.
  def embed_ahead
    reload
    before = snapshot_text
    text = nil
    transaction(requires_new: true) do
      yield
      # Details the save will refuse need no embedding.
      text = snapshot_text if valid?
      raise ActiveRecord::Rollback
    end
    return if text.nil? || (text == before && document && !removed?)

    [text, ContentPipeline::Embedder.embed(text)]
  rescue RubyLLM::Error, Faraday::Error
    nil
  ensure
    reload
  end

  # Something the service names changed outside its own form, like its
  # organization's name, so its current version no longer says what it
  # does. A new version does, credited to whoever made the change. It keeps
  # the sign-off on the version it replaces as it was, since nothing the
  # sign-off vouched for changed. Returns false when the version can't be
  # saved.
  def restate(by:)
    transaction do
      lock!
      add_version!(via: "form", by: by, keep_confirmation: true)
      true
    end
  # A service deleted meanwhile, or linked by someone else at the same time,
  # counts as not saved too, so the rest still get their versions.
  rescue ActiveRecord::RecordNotSaved, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound, ActiveRecord::RecordNotUnique
    false
  end

  # What a document of the service says: its name, its details, and whether
  # it is closed, so the same details always read the same and are embedded
  # the same.
  def snapshot_text
    [("Name: #{name}" if name), *detail_lines, ("Closed: Yes" if closed?)].compact.join("\n")
  end

  # Its details as "Label: value" lines, as its documents and chat read them,
  # in a fixed order.
  def detail_lines
    details = {
      "Offered by" => organization&.name,
      "Description" => description,
      "Categories" => category_names.join(", "),
      "Address" => address&.one_line,
      "Phone" => phone,
      "Email" => email,
      "Website" => website,
      "Hours" => hours
    }
    additional_details.sort_by { |key, _value| key.to_s }.each do |key, value|
      # The interface shows the source link, and the model must not write one.
      next if ContentPipeline::Parsers::Csv.header_key(key.to_s) == "source url"
      # false is a real answer, like "referral required: no".
      next if value.blank? && value != false
      # A second column for a field, like "Schedule" beside "Hours", holds the
      # row as imported, not the current value. The service's own field wins,
      # even when someone has emptied it. That holds for a column that only
      # reads like one of its fields, like "offered_by_id".
      next if ContentPipeline::Parsers::Csv.field_header?(key)
      label = key.to_s.humanize
      next if details.key?(label)

      details[label] = DetailText.format(value)
    end
    details.filter_map { |label, value| "#{label}: #{value}" if value.present? }
  end

  # Waiting for AI to fill in its blanks.
  def awaiting_enrichment?
    enrichment_requested? && enriched_at.nil?
  end

  # Asks AI to fill in its blanks, on behalf of whoever asked. The caller
  # queues EnrichServiceJob once this is saved.
  def request_enrichment(by: nil)
    self.enrichment_requested = true
    self.enriched_at = nil
    self.enrichment_requested_by = by
  end

  # A moderator removed it after a report.
  def removed?
    removed_at.present?
  end

  # A moderator takes it out of chat and off printouts after accepting a
  # report. Its current document is taken out of search too, so nothing it
  # says can be found until someone confirms its details through the form.
  def remove!
    transaction do
      update!(removed_at: Time.current)
      document&.update_column(:embedding, nil)
    end
  end

  # What admin pages call it, including while AI hasn't named it yet.
  def display_name
    name.presence || "Unnamed service"
  end

  # Brought in by an import. An import would bring it back if it were
  # deleted, so it is closed instead.
  def imported?
    service_documents.any? { |link| link.submitted_via == "import" }
  end

  # Additional details by their header as imports compare them, so "Intake Info",
  # "intake_info" and "INTAKE INFO" are all "intake info". The first of several wins.
  def details_by_header
    additional_details.each_with_object({}) do |(key, value), found|
      found[ContentPipeline::Parsers::Csv.header_key(key.to_s)] ||= value
    end
  end

  # A GeoPoint, or nil when there is no address or its location isn't known.
  def coordinates
    address&.coordinates
  end

  private

  # Its documents are kept as a record, but nothing they say can be found
  # once the service is gone. AI and the services form add a version under
  # this lock, so waiting for it means a version saved meanwhile is withdrawn
  # too, rather than left searchable with no service.
  def withdraw_documents_from_search
    lock!
    Document.where(id: service_documents.select(:document_id)).update_all(embedding: nil)
  end

  def additional_details_is_an_object
    errors.add(:additional_details, "must be a set of named values") unless additional_details.is_a?(Hash)
  end
end
