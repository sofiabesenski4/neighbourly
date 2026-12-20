# Optional search and filters for a printable flyer. An empty selection means
# all eligible resources in the default guide order.
# Not persisted; it validates the selection before handing it to
# FlyerGenerator.
class Flyer
  include ActiveModel::Model
  include ActiveModel::Attributes

  DEFAULT_SORT = "default"
  DISTANCE_SORT = "distance"
  SELECTION_SORT = "selection"
  SORT_OPTIONS = {"Category" => DEFAULT_SORT, "Name (A–Z)" => "asc", "Name (Z–A)" => "desc", "Distance" => DISTANCE_SORT}.freeze
  QUERY_LIMIT = 160
  DETAIL_LEVELS = %w[summary detailed].freeze
  DEFAULT_INCLUDE_MAP = "yes"
  DEFAULT_TEXT_SIZE = "15.5"
  TEXT_SIZE_PRESETS = {"Small" => "12", "Medium" => DEFAULT_TEXT_SIZE, "Large" => "20"}.freeze
  MIN_TEXT_SIZE = 8
  MAX_TEXT_SIZE = 25
  TEXT_SIZE_STEP = 0.5
  DETAIL_FIELDS = {
    "service" => ["Services"].freeze,
    "address" => %w[Address City].freeze,
    "distance" => ["Distance"].freeze,
    "phone" => ["Phone"].freeze,
    "eligibility" => ["Ages served", "Eligibility"].freeze,
    "notes" => ["Notes"].freeze,
    "intake" => ["Intake"].freeze
  }.freeze
  PDF_DETAIL_KEYS = %w[service address distance phone].freeze

  attribute :categories, default: -> { [] }
  attribute :service_ids
  attribute :organizations
  attribute :query, :string, default: ""
  attribute :sort, :string, default: DEFAULT_SORT
  attribute :detail_level, :string, default: "detailed"
  attribute :include_map, default: DEFAULT_INCLUDE_MAP
  attribute :text_size
  attribute :details

  # Optional place to measure distances from, as typed. FlyerOrigin looks it up when
  # the printout is generated, not here, because validating also runs for the live
  # preview, which shouldn't call an outside service.
  attribute :near, :string

  # Where the chosen location is, once it's known: from "Use my location", which the
  # browser's Geolocation API provides, or from checking a typed place.
  # They arrive as text from hidden form fields.
  attribute :lat, :string
  attribute :lng, :string

  validates :near, length: {maximum: 200}
  validate :categories_are_available
  validate :service_ids_are_usable
  validate :organizations_are_available
  validate :coordinates_are_usable
  validates :query, length: {maximum: QUERY_LIMIT}
  validates :sort, inclusion: {in: SORT_OPTIONS.values + [SELECTION_SORT]}
  validates :detail_level, inclusion: {in: DETAIL_LEVELS}
  validates :include_map, inclusion: {in: %w[yes no], message: "must be yes or no"}
  validate :text_size_is_supported
  validate :details_are_supported

  # Use the same persisted categories as the resource form. String IDs match
  # submitted checkbox values without coercing malformed input into an ID.
  def self.available_categories
    Category.order(:name, :id).pluck(:id, :name).to_h.transform_keys(&:to_s)
  end

  # Organizations offering at least one service a printout could list, by ID
  # as a string, like available_categories.
  def self.available_organizations
    Organization.where(id: Service.visible.select(:organization_id)).alphabetical.pluck(:id, :name).to_h.transform_keys(&:to_s)
  end

  def categories=(value)
    super(id_list(value))
  end

  # A missing list is the standard form submission. An explicit empty list
  # means the person removed every resource from their printout.
  %i[organizations service_ids].each do |name|
    define_method(:"#{name}=") { |value| super(value.nil? ? nil : id_list(value)) }
  end

  %i[near lat lng].each do |name|
    define_method(:"#{name}=") { |value| super(value.to_s.strip.presence) }
  end

  # The submitted device location as a GeoPoint, or nil if there isn't a usable one.
  #
  # Rounded to 3 decimal places, about 100 m, which is plenty for walking estimates
  # and avoids handling someone's exact position. The browser code rounds too, so this
  # only matters for a request that didn't come from our page.
  def coordinates
    latitude = Float(lat, exception: false) if lat
    longitude = Float(lng, exception: false) if lng
    return unless latitude&.between?(-90, 90) && longitude&.between?(-180, 180)

    GeoPoint.new(lat: latitude.round(3), lng: longitude.round(3))
  end

  def query=(value)
    super(value.to_s.strip)
  end

  def filters
    {categories: categories}.tap do |filters|
      filters[:organizations] = organizations unless organizations.nil?
      filters[:query] = query if query.present?
      filters[:sort] = sort if sort != DEFAULT_SORT
    end
  end

  # The filters CategorySearch and FlyerGenerator apply, so the preview and the
  # printout list the same resources.
  def search_filters
    filters = self.filters
    # A complete manual selection is the full guide, including uncategorized resources.
    if sort != SELECTION_SORT && categories.any? && categories.size == self.class.available_categories.size
      filters[:categories] = []
    end
    if organizations.present? && organizations.size == self.class.available_organizations.size
      filters.delete(:organizations)
    end
    filters[:service_ids] = service_ids if service_ids
    filters
  end

  # Why a printout came out empty, checking the most specific choice first.
  def empty_result_message
    if service_ids
      "None of the selected resources are available to print. Refresh the preview and choose again."
    elsif organizations == []
      "Choose at least one organization to print."
    elsif query.present?
      "No resources match your search."
    elsif search_filters[:organizations]
      "No resources from those organizations match. Try another selection."
    elsif categories.empty?
      "No resources are available to print."
    else
      "No resources matched those categories. Try another selection."
    end
  end

  # Where the printout measures distances from, if anywhere. Coordinates are used when
  # the page has them, which never calls the geocoder. The preview only uses those, so
  # that changing categories can't send anything to an outside service.
  # With lookup, a typed place alone is looked up: that's the form without
  # JavaScript, or a place the builder couldn't check during an outage.
  def origin(lookup: false)
    return FlyerOrigin.from_coordinates(coordinates, label: near) if coordinates

    FlyerOrigin.locate(near) if lookup && near
  end

  def pdf_options
    {}.tap do |options|
      options[:detail_level] = detail_level if sort == SELECTION_SORT && detail_level == "summary"
      options[:include_map] = false if include_map == "no"
      options[:text_size_px] = text_size.to_f if text_size
      hidden_labels = DETAIL_FIELDS.values_at(*(PDF_DETAIL_KEYS - selected_details)).flatten
      options[:hidden_detail_labels] = hidden_labels if hidden_labels.any?
    end
  end

  def selected_details
    return DETAIL_FIELDS.keys if details.nil? || errors[:details].any?

    details.reject(&:empty?).uniq
  end

  private

  def id_list(value)
    Array(value).compact_blank.map(&:to_s).uniq
  end

  def details_are_supported
    return if details.nil?
    return if details.is_a?(Array) && details.all? { |key| key == "" || DETAIL_FIELDS.key?(key) }

    errors.add(:details, "must be a list of supported resource details")
  end

  def text_size_is_supported
    return if text_size.nil?
    return if /\A\d{1,2}(?:\.[05]0*)?\z/.match?(text_size) &&
      text_size.to_f.between?(MIN_TEXT_SIZE, MAX_TEXT_SIZE)

    errors.add(:text_size, "must be between #{MIN_TEXT_SIZE} and #{MAX_TEXT_SIZE} pixels in #{TEXT_SIZE_STEP} pixel increments")
  end

  def coordinates_are_usable
    return if lat.nil? && lng.nil?
    return if coordinates

    errors.add(:base, "We couldn't read your device's location. Try again, or type a nearby place.")
  end

  def organizations_are_available
    return if organizations.blank?

    if (unknown = organizations - self.class.available_organizations.keys).any?
      errors.add(:organizations, "include unknown options: #{unknown.join(", ")}")
    end
  end

  def categories_are_available
    if (unknown = categories - self.class.available_categories.keys).any?
      errors.add(:categories, "include unknown options: #{unknown.join(", ")}")
    end
  end

  def service_ids_are_usable
    return if service_ids.nil? && sort != SELECTION_SORT

    if service_ids.blank?
      errors.add(:base, "Choose at least one resource to include in your printout.")
    elsif service_ids.any? { |id| !id.match?(/\A[1-9][0-9]{0,18}\z/) || id.to_i > 2**63 - 1 }
      errors.add(:base, "The selected resources could not be read.")
    end
  end
end
