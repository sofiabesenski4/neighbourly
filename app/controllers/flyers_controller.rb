class FlyersController < ApplicationController
  # The printout opens in its own tab rather than in a frame on this page, so this
  # screen keeps the app-wide policy that blocks all embedded content.

  before_action :no_store, only: [:create, :from_questionnaire, :preview], if: -> { request.post? }
  before_action :reject_malformed_selection

  # Flyers are open to anonymous users so outreach workers and neighbours can
  # print one without an account. Building a PDF will not be cheap, so keep a
  # per-IP ceiling that a shared library or shelter connection won't hit.
  rate_limit to: 30, within: 1.hour, name: "create",
    by: -> { request.remote_ip },
    with: -> { rate_limit_exceeded("We've made a lot of flyers for this connection. Please try again later.") },
    only: :create

  # Each check calls the geocoder for an anonymous visitor, so this also stops the site
  # being used as a free way into that service. It allows for corrections per printout.
  rate_limit to: 60, within: 1.hour, name: "locate",
    by: -> { request.remote_ip },
    with: -> { render json: {errors: ["We've checked a lot of places for this connection. Please try again later."]}, status: :too_many_requests },
    only: :locate

  # Allow ten live previews per printable guide without consuming the PDF quota.
  rate_limit to: 300, within: 1.hour, name: "preview",
    by: -> { request.remote_ip },
    with: -> { render json: {errors: ["We've looked up a lot of resources for this connection. Please try again later."]}, status: :too_many_requests },
    only: :preview, if: -> { request.format.json? }

  def new
    attributes = flyer_params.flyer_attributes
    @flyer = Flyer.new(attributes)
    @flyer.categories = Flyer.available_categories.keys unless attributes.key?(:categories)
    return if @flyer.valid?

    render :new, status: :unprocessable_content
  end

  def from_questionnaire
    @flyer = Flyer.new(flyer_params.flyer_attributes.slice(:categories, :query, :sort, :lat, :lng))
    unless @flyer.valid?
      render :new, status: :unprocessable_content
      return
    end

    if (point = @flyer.coordinates)
      @flyer.lat = point.lat
      @flyer.lng = point.lng
    end
    render :new
  end

  def preview
    @flyer = Flyer.new(flyer_params.flyer_attributes)
    return render_flyer_errors unless @flyer.valid?

    if request.format.html?
      filters = @flyer.filters.compact_blank
      filters[:organizations] = [""] if @flyer.organizations == []
      destination = filters.empty? ? new_flyer_path : new_flyer_path(flyer: filters)
      redirect_to destination
      return
    end

    origin = @flyer.origin
    sections = CategorySearch.call(**@flyer.search_filters, origin: origin)
    respond_to do |format|
      format.json { render json: FlyerPreview.new(sections, origin: origin).as_json }
    end
  rescue ActiveRecord::ConnectionNotEstablished, ActiveRecord::ConnectionFailed => error
    Rails.error.report(error, context: {feature: "category_preview", categories: @flyer&.categories})
    message = "We couldn't load those resources. Please try again."
    respond_to do |format|
      format.html do
        @flyer ||= Flyer.new
        @flyer.errors.add(:base, message)
        render :new, status: :service_unavailable
      end
      format.json { render json: {errors: [message]}, status: :service_unavailable }
    end
  end

  # Checks a typed place when someone adds distances to their guide.
  # `located` is false when the geocoder is down: the place might be fine, and the page
  # lets the person carry on, because the guide can still print. Otherwise the page
  # keeps the coordinates for the preview and printout, so it needn't look up again.
  def locate
    @flyer = Flyer.new(flyer_params.flyer_attributes)
    unless @flyer.valid?
      render json: {errors: @flyer.errors.full_messages}, status: :unprocessable_content
      return
    end

    origin = @flyer.near && FlyerOrigin.locate(@flyer.near)
    if origin&.located?
      render json: {located: true, lat: origin.point.lat.round(3), lng: origin.point.lng.round(3)}
    elsif origin
      render json: {located: false}
    else
      render json: {errors: [NEAR_NOT_FOUND]}, status: :unprocessable_content
    end
  end

  def create
    @flyer = Flyer.new(flyer_params.flyer_attributes.to_h.merge(flyer_params.print_settings))
    return render_flyer_errors unless @flyer.valid?

    origin = @flyer.origin(lookup: true)
    if @flyer.near && origin.nil?
      @flyer.errors.add(:base, NEAR_NOT_FOUND)
      return render_flyer_errors
    end

    pdf = FlyerGenerator.call(**@flyer.search_filters, **@flyer.pdf_options, origin: origin, site_url: root_url)
    if pdf.present?
      send_data pdf, filename: "neighbourly-flyer.pdf", type: "application/pdf", disposition: "inline"
    elsif request.format.pdf?
      render json: {errors: [@flyer.empty_result_message]}, status: :not_found
    else
      redirect_to new_flyer_path, notice: @flyer.empty_result_message
    end
  rescue ActiveRecord::ConnectionNotEstablished, ActiveRecord::ConnectionFailed => error
    Rails.error.report(error, context: {feature: "category_flyer", categories: @flyer&.categories})
    message = "We couldn't create the flyer. Please try again."
    if request.format.pdf?
      render json: {errors: [message]}, status: :service_unavailable
    else
      redirect_to new_flyer_path, alert: message
    end
  end

  private

  # Landmarks like "Central Library" and shorthand like "Douglas & Yates" don't get a
  # trustworthy match from the geocoder, so this shows the forms that do work.
  NEAR_NOT_FOUND = "We couldn't find that location. Try a street address or intersection, " \
    "like 919 Pandora Ave or Douglas St and Yates St."
  private_constant :NEAR_NOT_FOUND

  # Builder pages expect a JSON error for their preview and PDF requests. A form
  # submitted without JavaScript gets the page again, showing the errors.
  def render_flyer_errors
    if request.format.json? || request.format.pdf?
      render json: {errors: @flyer.errors.full_messages}, status: :unprocessable_content
    else
      render :new, status: :unprocessable_content
    end
  end

  # A malformed filter is an error, rather than an instruction to show all.
  def reject_malformed_selection
    return if flyer_params.errors.empty?

    @flyer = Flyer.new
    @flyer.errors.merge!(flyer_params.errors)
    render_flyer_errors
  end

  def flyer_params
    @flyer_params ||= FlyerParams.new(params)
  end
end
