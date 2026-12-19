class ReportsController < ApplicationController
  before_action :authenticate_user!, except: [:create]
  after_action :verify_authorized

  # Reporting is deliberately open to anonymous users, which makes it the
  # easiest way to flood the moderation queue. Limit tightly on the document
  # being reported, since nobody needs to report the same listing repeatedly,
  # and keep the per-IP ceiling loose so a busy shelter or library connection
  # does not run out of reports for everyone behind it.
  rate_limit to: 3, within: 1.hour,
    by: -> { "#{request.remote_ip}:#{nested_param(:report, :document_id)}" },
    with: -> { rate_limit_exceeded("You've already reported this listing. Thank you — our moderators will review it.") },
    only: :create, name: "per-document"
  rate_limit to: 30, within: 1.hour,
    by: -> { request.remote_ip },
    with: -> { rate_limit_exceeded("We've received a lot of reports from this connection. Please try again later.") },
    only: :create, name: "per-ip"

  def index
    authorize Report
    @reports = policy_scope(Report).most_recent.includes(document: [:source, :service_document, {service: :document}], user: [])
  end

  def create
    @report = Report.new(report_params)
    @report.user = current_user if user_signed_in?
    authorize @report

    if @report.save
      redirect_back fallback_location: root_path, notice: "Thank you. Your report has been submitted."
    else
      redirect_back fallback_location: root_path, alert: @report.errors[:details].first || "Could not submit report. Please try again."
    end
  end

  def dismiss
    @report = Report.find(params[:id])
    authorize @report, :update?

    # Locked the same way as accepting a removal, so a report another
    # moderator accepted meanwhile keeps its service's "Needs confirmation".
    dismissed = @report.document.with_lock do
      next false unless @report.reload.pending?

      @report.update!(status: "dismissed")
    end
    return redirect_to(reports_path, alert: "This report was already handled.") unless dismissed

    redirect_to reports_path, notice: "Report dismissed."
  end

  def validate
    @report = Report.find(params[:id])
    authorize @report, :update?

    document = @report.document
    service = document.service

    # Accepting the report and removing what it reported happen together, so
    # a report is never accepted while its service stays in chat or on
    # printouts. The moderator chose to remove it, so its service goes too,
    # whichever version was reported, until someone confirms its details
    # again. Locked, so a report another moderator handled meanwhile is left
    # as they decided. The service is locked before its document, the same
    # order as saving its form, so the two never wait on each other.
    accepted = Report.transaction do
      service&.lock!
      document.lock!
      next false unless @report.reload.pending?

      document.reports.pending.update_all(status: "valid")
      document.update_column(:embedding, nil)
      service&.remove!
      true
    end
    return redirect_to(reports_path, alert: "This report was already handled.") unless accepted

    redirect_to reports_path, notice: "Removal accepted. '#{service&.display_name || document.title}' has been removed from #{helpers.removal_places(document)}."
  end

  private

  def report_params
    params.expect(report: [:document_id, :reason, :details])
  end
end
