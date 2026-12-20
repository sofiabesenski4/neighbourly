module MessagesHelper
  def reference_source_url(source)
    uri = URI.parse(source.url.to_s)
    uri.to_s if uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    nil
  end

  # A reference read into a service goes by the service's current name, so it
  # matches what printouts and admins call it.
  def reference_title(document)
    document.service&.name.presence || document.title.presence || "Untitled reference"
  end
end
