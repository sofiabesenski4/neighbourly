require "resolv"
require "ipaddr"

module ContentPipeline
  # Fetches raw content from a Source's URL over HTTP.
  # Returns the response body as a string.
  class Fetcher
    ALLOWED_SCHEMES = %w[http https].freeze

    # Ranges that should never be reachable from a user-supplied URL. IPAddr
    # covers loopback, private and link-local itself; these are the ones it has
    # no predicate for. 169.254.169.254 (cloud instance metadata) falls under
    # link-local, which is the single most important one to keep blocked.
    BLOCKED_RANGES = [
      IPAddr.new("0.0.0.0/8"),      # "this network"
      IPAddr.new("100.64.0.0/10"),  # carrier-grade NAT
      IPAddr.new("192.0.0.0/24"),   # IETF protocol assignments
      IPAddr.new("192.0.2.0/24"),   # TEST-NET-1
      IPAddr.new("198.18.0.0/15"),  # benchmarking
      IPAddr.new("240.0.0.0/4"),    # reserved
      IPAddr.new("::/128"),         # unspecified
      IPAddr.new("64:ff9b::/96")    # IPv4/IPv6 translation
    ].freeze

    # Seconds to wait for a connection, and for each read, before giving up.
    TIMEOUT = 15

    # A source is a feed or a page of listings. Anything past this is not one,
    # and reading it whole would only exhaust the worker's memory.
    MAX_BYTES = 10.megabytes

    def initialize(source)
      @source = source
    end

    def call
      uri, address = validated_uri

      http = Net::HTTP.new(uri.host, uri.port)
      # Connect to the address that was checked. Left to itself Net::HTTP
      # resolves the host again, and a second answer could point inside our
      # network. The hostname is still used for TLS and the Host header.
      http.ipaddr = address.to_s
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = TIMEOUT
      http.read_timeout = TIMEOUT
      http.write_timeout = TIMEOUT

      http.request(Net::HTTP::Get.new(uri)) do |response|
        unless response.is_a?(Net::HTTPSuccess)
          raise FetchError, "Failed to fetch #{@source.url}: HTTP #{response.code}"
        end

        return read_capped(response)
      end
    rescue SocketError, SystemCallError, Timeout::Error, OpenSSL::SSL::SSLError, IOError, Net::HTTPBadResponse => e
      raise FetchError, "Failed to fetch #{@source.url}: #{e.message}"
    end

    class FetchError < StandardError; end

    private

    # A Source URL is operator-supplied rather than public input, but it is still
    # a URL this server will dereference, so treat it as untrusted: restrict the
    # scheme, and refuse anything resolving inside our own network or to a cloud
    # metadata endpoint. Net::HTTP does not follow redirects, so a
    # 3xx to an internal host cannot slip past this check.
    def validated_uri
      uri = URI.parse(@source.url)

      unless ALLOWED_SCHEMES.include?(uri.scheme)
        raise FetchError, "Refusing to fetch #{@source.url}: only http and https are allowed"
      end

      if uri.host.blank?
        raise FetchError, "Refusing to fetch #{@source.url}: no host"
      end

      addresses = resolve(uri.host)

      if addresses.empty?
        raise FetchError, "Refusing to fetch #{@source.url}: host did not resolve"
      end

      if addresses.any? { |address| blocked?(address) }
        raise FetchError, "Refusing to fetch #{@source.url}: host resolves to a non-public address"
      end

      [uri, addresses.first]
    rescue URI::InvalidURIError => e
      raise FetchError, "Refusing to fetch #{@source.url}: #{e.message}"
    end

    def read_capped(response)
      body = +""
      response.read_body do |chunk|
        body << chunk
        if body.bytesize > MAX_BYTES
          raise FetchError, "Refusing to fetch #{@source.url}: larger than #{MAX_BYTES / 1.megabyte} MB"
        end
      end
      body
    end

    def resolve(host)
      Resolv.getaddresses(host).filter_map do |address|
        IPAddr.new(address)
      rescue IPAddr::InvalidAddressError
        nil
      end
    end

    def blocked?(address)
      return true if address.loopback? || address.private? || address.link_local?

      BLOCKED_RANGES.any? { |range| range.include?(address) }
    end
  end
end
