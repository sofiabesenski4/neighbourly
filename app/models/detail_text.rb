# One extra detail of a service as text, the same on its page, in its
# documents and in chat. true and false read as "Yes" and "No", and a plain
# list as "a, b, c". Nested values are shown as indented JSON, so nothing is
# hidden.
module DetailText
  def self.format(value)
    case value
    when true then "Yes"
    when false then "No"
    when Hash then JSON.pretty_generate(value)
    when Array
      nested = value.any? { |item| item.is_a?(Hash) || item.is_a?(Array) }
      nested ? JSON.pretty_generate(value) : value.join(", ")
    else value.to_s
    end
  end
end
