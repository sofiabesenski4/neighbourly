require "rails_helper"

# Documents are records of what a source or a person said. They are read
# here, and deleted only when no service relies on them. Services are changed
# through their own form, which adds a document.
RSpec.describe "Documents", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:admin) { User.create!(email: "admin@example.com", password: "password123", admin: true) }
  let(:regular_user) { User.create!(email: "user@example.com", password: "password123") }
  let(:source) { Source.create!(name: "Directory", source_type: "csv") }
  let(:document) { source.documents.create!(title: "Test Shelter", content: "Name: Test Shelter\nCity: Victoria") }

  before { allow(ContentPipeline::Embedder).to receive(:embed).and_return(Array.new(1536, 0.0)) }

  it "has no form of its own, since the services form adds documents" do
    expect(Rails.application.routes.url_helpers).not_to respond_to(:new_document_path, :edit_document_path)
  end

  describe "GET /documents/:id" do
    it "shows an admin what the document says, and the service it backs" do
      sign_in admin
      service = source.services.create!(name: "Test Shelter", document: document)

      get document_path(document)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Name: Test Shelter", "Directory", %(href="#{service_path(service)}"), "Current")
    end

    it "is closed to regular accounts" do
      sign_in regular_user

      get document_path(document)

      expect(response).to redirect_to(root_path)
    end
  end

  describe "DELETE /documents/:id" do
    context "as admin" do
      before { sign_in admin }

      it "deletes a document no service relies on" do
        document

        expect { delete document_path(document) }.to change(Document, :count).by(-1)
        expect(response).to redirect_to(sources_path)
      end

      # It is the service's record of where its details came from.
      it "keeps a document that backs a service" do
        source.services.create!(name: "Test Shelter", document: document)

        expect { delete document_path(document) }.not_to change(Document, :count)
        expect(response).to redirect_to(document_path(document))
        expect(flash[:alert]).to include("backs a service")
      end

      it "redirects to the source page it was deleted from" do
        delete document_path(document), headers: {"HTTP_REFERER" => source_url(source)}

        expect(response).to redirect_to(source_url(source))
      end

      it "redirects to sources when the referer is the document page or invalid" do
        delete document_path(document), headers: {"HTTP_REFERER" => document_url(document)}
        expect(response).to redirect_to(sources_path)

        other = source.documents.create!(title: "Other", content: "Other")
        delete document_path(other), headers: {"HTTP_REFERER" => "not a valid url"}
        expect(response).to redirect_to(sources_path)
      end
    end

    it "is closed to regular accounts" do
      sign_in regular_user
      document

      expect { delete document_path(document) }.not_to change(Document, :count)
    end
  end
end
