# The live preview's sections as JSON, with each category's colour and its resources
# as cards.
class FlyerPreview
  def initialize(sections, origin:)
    @sections = sections
    @origin = origin
  end

  def as_json(*)
    palette = FlyerCategoryPalette.new(@sections.reject(&:label).map(&:name))
    {categories: @sections.map { |section|
      colour = section.label ? nil : palette.colour_for(section.name)
      {key: section.category&.id&.to_s, name: section.name,
       colour: colour,
       resources: section.resources.map { |resource| ResourceCard.new(resource, origin: @origin).as_json }}
    }}
  end
end
