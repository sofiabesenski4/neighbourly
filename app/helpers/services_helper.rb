module ServicesHelper
  # How screen readers name each of Service::SORTS. Most read as their own name.
  SORT_LABELS = Service::SORTS.keys.index_with(&:itself).merge("updated" => "last updated", "confirmed" => "last confirmed").freeze

  def sort_label(column)
    SORT_LABELS.fetch(column, "name")
  end

  # A header link that sorts the services table by its column. Clicking the
  # column it is already sorted by reverses the order.
  def service_sort_link(label, column)
    current = @sort == column
    direction = (current && @direction == "asc") ? "desc" : "asc"
    arrow = {"asc" => " ↑", "desc" => " ↓"}.fetch(@direction) if current
    link_to "#{label}#{arrow}", services_path(sort: column, direction: direction),
      class: "admin-link", aria: {label: "Sort by #{sort_label(column)}, #{(direction == "asc") ? "ascending" : "descending"}"}
  end

  def service_sort_state(column)
    return "none" unless @sort == column

    (@direction == "asc") ? "ascending" : "descending"
  end
end
