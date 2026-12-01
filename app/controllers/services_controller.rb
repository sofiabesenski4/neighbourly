class ServicesController < ApplicationController
  before_action :authenticate_user!
  before_action :set_service, only: [:show, :edit, :update, :destroy, :confirm]
  after_action :verify_authorized

  def index
    authorize Service
    @sort = Service::SORTS.key?(params[:sort]) ? params[:sort] : "name"
    @direction = (params[:direction] == "desc") ? "desc" : "asc"
    @services = policy_scope(Service).sorted_by(@sort, @direction).includes(:organization, :categories, :address, :current_service_document)
  end

  def show
    authorize @service
  end

  def new
    authorize Service
    # Opened from an organization's page, the new service starts linked to
    # it. A member's always belongs to their organization.
    organization_id = current_user.admin? ? params[:organization_id] : current_user.organization_id
    @service = Service.new(organization_id: organization_id)
  end

  def create
    authorize Service
    # The person adding it is the source of a service added here.
    @service = Source.form_entry_source.services.build
    attributes = service_params
    attributes[:organization_id] = current_user.organization_id unless current_user.admin?
    if @service.submit(attributes, by: current_user, enrich: enrich?)
      enrich_later
      redirect_to @service, notice: "Service '#{@service.display_name}' was created."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    authorize @service
  end

  def update
    authorize @service
    if @service.submit(service_params, by: current_user, enrich: enrich?)
      enrich_later
      redirect_to @service, notice: "Service '#{@service.display_name}' was updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  # Someone who can edit a service checked its details are still right.
  def confirm
    authorize @service, :update?
    how = params[:confirmation_method]
    if @service.document.nil?
      redirect_to @service, alert: "Submit its details through the form first, so there is a version to confirm."
    elsif @service.removed?
      redirect_to edit_service_path(@service), alert: "A moderator removed this service. Save its details here to confirm them and bring it back."
    elsif !Service::CHECKING_METHODS.key?(how)
      redirect_to @service, alert: "Choose how you confirmed the details."
    elsif @service.confirm!(by: current_user, method: how, version: params[:document_id])
      redirect_to @service, notice: "Service '#{@service.display_name}' was confirmed #{Service::CONFIRMATION_METHODS[how]}."
    else
      redirect_to @service, alert: "Its details changed while you were checking them. Check the new details, then confirm again."
    end
  end

  def destroy
    authorize @service
    @service.destroy!
    redirect_to services_path, notice: "Service '#{@service.display_name}' was deleted.", status: :see_other
  end

  private

  # Whoever adds or edits a service can ask AI to fill in what they left
  # blank, the same as a source that uses AI.
  def enrich?
    params.dig(:service, :enrich) == "1"
  end

  # The service is saved by now, so a queue that won't take the job is
  # reported rather than turned into an error page.
  def enrich_later
    EnrichServiceJob.perform_later(@service) if @service.awaiting_enrichment?
  rescue ActiveJob::EnqueueError, SolidQueue::Job::EnqueueError => e
    Rails.error.report(e, context: {service_id: @service.id})
    flash[:alert] = "The service was saved, but AI couldn't be asked to fill it in. Save it again with the AI box ticked to retry."
  end

  def set_service
    @service = Service.find(params[:id])
  end

  # Only admins choose which organization offers a service. A member's
  # services stay with their organization.
  def service_params
    fields = [:name, :description, :hours, :phone, :email, :website, :closed,
      category_ids: [], address_attributes: [:id, :street_address, :city, :province, :postal_code, :country]]
    fields.unshift(:organization_id) if current_user.admin?
    params.require(:service).permit(*fields)
  end
end
