# A document is a record of what a source or a person said: an imported row,
# a web page chunk, or a service form submission. Services are changed
# through their own form, which adds a document, so documents are only read
# here, or deleted when nothing relies on them.
class DocumentsController < ApplicationController
  before_action :authenticate_user!
  before_action :set_document
  after_action :verify_authorized

  def show
    authorize @document
  end

  def destroy
    authorize @document
    # A document that backed a service is its record of where a detail came
    # from, so it is kept.
    if @document.service
      redirect_to @document, alert: "This document backs a service, so it is kept as its record. Close or delete the service instead."
      return
    end

    title = @document.title
    @document.destroy!
    redirect_to referer_or_default_path, notice: "Document '#{title}' was deleted.", status: :see_other
  end

  private

  def referer_or_default_path
    return sources_path if request.referer&.match?(/\/documents\/\d+/)

    URI.parse(request.referer.to_s).path.presence || sources_path
  rescue URI::InvalidURIError
    sources_path
  end

  def set_document
    @document = Document.find(params[:id])
  end
end
