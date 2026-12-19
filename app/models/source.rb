class Source < ApplicationRecord
  has_many :documents, dependent: :destroy
  has_many :services, dependent: :destroy
  has_many :organizations, dependent: :nullify

  # Open source pages refresh when a source changes, so admins see ingestion
  # start, finish or fail without reloading. The sources list listens on one
  # "sources" stream rather than subscribing to every source on it.
  broadcasts_refreshes
  after_commit -> { broadcast_refresh_later_to "sources" }, on: [:update, :destroy]

  # A blank URL is stored as NULL, so a source either has a URL or has none.
  normalizes :url, with: ->(url) { url.strip.presence }

  validates :name, presence: true
  validates :url, presence: true, unless: -> { form? || csv? }
  validates :source_type, presence: true, inclusion: {in: %w[html form csv]}

  # Uploads are ingested by IngestSourceJob. Form entries are never ingested
  # and have no status.
  enum :ingestion_status,
    {pending: "pending", ingesting: "ingesting", succeeded: "succeeded", failed: "failed"},
    prefix: :ingestion, validate: {allow_nil: true}

  scope :html_sources, -> { where(source_type: "html") }
  scope :form_sources, -> { where(source_type: "form") }
  scope :csv_sources, -> { where(source_type: "csv") }
  # Sources the pipeline can re-fetch: a parsed type with an origin URL.
  # Form entries and URL-less uploads have nothing to fetch.
  # A source being deleted is left out.
  scope :fetchable, -> { where(source_type: %w[html csv], deletion_requested_at: nil).where.not(url: [nil, ""]) }

  def html?
    source_type == "html"
  end

  def form?
    source_type == "form"
  end

  def csv?
    source_type == "csv"
  end

  # DestroySourceJob deletes the source in the background.
  def deleting?
    deletion_requested_at.present?
  end

  # Only CSV rows are enriched, so the choice means nothing for other types.
  def enrich_documents?
    csv? && super
  end

  # Form Entries holds every form and AI version. AI fills in services side
  # by side, so several may look for it before it exists. Only one is made.
  def self.form_entry_source
    find_by(source_type: "form") || create_or_find_by!(source_type: "form") { |source| source.name = "Form Entries" }
  end
end
