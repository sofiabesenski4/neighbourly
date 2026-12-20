# The shape of a submitted flyer selection, checked before Flyer sees it.
# A malformed filter is an error, rather than an instruction to show all.
class FlyerParams
  LIST_FIELDS = %w[categories organizations service_ids].freeze
  TEXT_FIELDS = %w[query sort near lat lng detail_level].freeze

  def initialize(params)
    @params = params
  end

  # Reported against a Flyer so the messages read like its own validation errors.
  # Empty when no selection was sent.
  def errors
    @errors ||= ActiveModel::Errors.new(Flyer.new).tap do |errors|
      next unless @params.key?(:flyer)

      input = @params[:flyer]
      unless input.is_a?(ActionController::Parameters)
        errors.add(:categories, "must be provided as a list")
        next
      end

      unexpected = input.keys - LIST_FIELDS - TEXT_FIELDS
      errors.add(:base, "Unsupported flyer filters: #{unexpected.join(", ")}") if unexpected.any?
      input.slice(*TEXT_FIELDS).each do |field, value|
        errors.add(field, "must be text") unless value.is_a?(String)
      end
      input.slice(*LIST_FIELDS).each do |field, value|
        if !value.nil? && !(value.is_a?(Array) && value.all?(String))
          errors.add(field, "must be provided as a list")
        end
      end
    end
  end

  def flyer_attributes
    flyer = @params.fetch(:flyer, {})
    flyer.is_a?(ActionController::Parameters) ? flyer.permit(*TEXT_FIELDS, LIST_FIELDS.index_with { [] }) : {}
  end

  def print_settings
    return {} unless @params.key?(:print_settings)

    settings = @params[:print_settings]
    return {include_map: nil} unless settings.is_a?(ActionController::Parameters)

    %i[include_map text_size].each_with_object({}) do |key, options|
      next unless settings.key?(key)

      value = settings[key]
      options[key] = value.is_a?(String) ? value : ""
    end.tap { |options| options[:details] = settings[:details] if settings.key?(:details) }
  end
end
