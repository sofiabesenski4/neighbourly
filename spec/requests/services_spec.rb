require "rails_helper"

RSpec.describe "Services", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:admin) { User.create!(email: "services-admin@example.com", password: "password123", admin: true) }
  let(:user) { User.create!(email: "services-member@example.com", password: "password123") }
  let(:organization) { Organization.create!(name: "Our Place Society") }
  let(:meals) { Category.create!(name: "Meals") }
  let(:service) do
    backed_service(Source.form_entry_source.services, name: "Community lunch", organization: organization,
      document: Source.form_entry_source.documents.create!(title: "Community lunch", content: "Name: Community lunch"))
  end

  # A service's form submissions are documents, embedded as they are saved.

  it "is closed to regular accounts" do
    sign_in user

    get services_path
    expect(response).to redirect_to(root_path)

    post services_path, params: {service: {name: "Sneaky"}}
    expect(Service.count).to eq(0)
  end

  context "as an admin" do
    before { sign_in admin }

    it "lists services with the organization that offers each" do
      service
      Source.form_entry_source.services.create!(name: "Bike repair", address_attributes: {city: "Victoria"})

      get services_path

      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      expect(page.css("tbody tr td:first-child a").map(&:text)).to eq(["Bike repair", "Community lunch"])
      expect(page.css("thead th").map { |th| th.text.squish }).to include("Name ↑", "Offered by", "City", "Phone", "Categories", "Updated")
      expect(page.text.squish).to include("Our Place Society", "Victoria")
    end

    it "sorts the table by a column, either way, with blank values last" do
      service
      Source.form_entry_source.services.create!(name: "Bike repair", address_attributes: {city: "Victoria"})
      Source.form_entry_source.services.create!(name: "Arts drop-in", address_attributes: {city: "Esquimalt"})

      names = ->(params) {
        get services_path, params: params
        Nokogiri::HTML(response.body).css("tbody tr td:first-child a").map(&:text)
      }

      expect(names.call(sort: "city")).to eq(["Arts drop-in", "Bike repair", "Community lunch"])
      expect(names.call(sort: "city", direction: "desc")).to eq(["Bike repair", "Arts drop-in", "Community lunch"])
      expect(names.call(sort: "organization")).to eq(["Community lunch", "Arts drop-in", "Bike repair"])
      expect(names.call(sort: "name", direction: "desc")).to eq(["Community lunch", "Bike repair", "Arts drop-in"])
      expect(Nokogiri::HTML(response.body).at_css("th[aria-sort='descending']").text.squish).to eq("Name ↓")
      expect(names.call(sort: "id; DROP TABLE services")).to eq(["Arts drop-in", "Bike repair", "Community lunch"])
    end

    it "starts a new service linked to the organization it was opened from" do
      get new_service_path(organization_id: organization.id)

      expect(response).to have_http_status(:ok)
      selected = Nokogiri::HTML(response.body).at_css("select#service_organization_id option[selected]")
      expect(selected.text).to eq("Our Place Society")
    end

    it "creates a service as an admin entry, with its organization and categories" do
      post services_path, params: {service: {
        name: "Community lunch", organization_id: organization.id, category_ids: [meals.id],
        address_attributes: {street_address: "919 Pandora Ave", city: "Victoria", province: "BC", country: "Canada"}
      }}

      created = Service.last
      expect(response).to redirect_to(service_path(created))
      expect(created.organization).to eq(organization)
      expect(created.source).to eq(Source.form_entry_source)
      expect(created.category_names).to eq(["Meals"])
      expect(created.address).to have_attributes(street_address: "919 Pandora Ave", state: "BC", addressable: created)
    end

    # A record of who said what: each submission that changes the service is a version.
    it "adds a version for each submission that changes the service, and none for the same details again" do
      post services_path, params: {service: {name: "Community lunch", hours: "Noon", category_ids: [meals.id]}}
      created = Service.last
      expect(created.document).to have_attributes(source: Source.form_entry_source,
        content: "Name: Community lunch\nCategories: Meals\nHours: Noon")
      expect(created.service_documents.sole).to have_attributes(submitted_via: "form", submitted_by: admin, current: true)

      expect { patch service_path(created), params: {service: {name: "Community lunch", hours: "Noon"}} }
        .not_to change(Document, :count)
      expect { patch service_path(created), params: {service: {hours: "Daily"}} }
        .to change(Document, :count).by(1)
      expect(created.reload.document.content).to include("Hours: Daily")
    end

    it "keeps the service as it was when its document can't be embedded" do
      service
      allow(ContentPipeline::Embedder).to receive(:embed).and_raise(RubyLLM::Error, "embedding service unavailable")

      patch service_path(service), params: {service: {hours: "Daily"}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include("Failed to generate embedding")
      expect(service.reload.hours).to be_nil
    end

    # A form version belongs to Form Entries, but chat still points to where the service came from.
    it "keeps citing an imported service's own source once it is changed through the form" do
      source = Source.create!(name: "Victoria directory", url: "https://example.org/directory", source_type: "csv")
      imported = backed_service(source.services, name: "Harbour Lunch", document: source.documents.create!(title: "Row", content: "Row"))

      patch service_path(imported), params: {service: {hours: "Daily"}}

      expect(imported.reload.document.source).to eq(Source.form_entry_source)
      expect(imported.document.cited_source).to eq(source)
    end

    it "counts every submission as a sign-off through the form, changed or not" do
      post services_path, params: {service: {name: "Community lunch"}}
      created = Service.last
      expect(created).to have_attributes(confirmed_by: admin, confirmation_method: "form")

      created.confirm!(by: admin, method: "phone")
      patch service_path(created), params: {service: {name: "Community lunch"}}

      expect(created.reload).to have_attributes(confirmed_by: admin, confirmation_method: "form")
      expect(created.documents.count).to eq(1)
    end

    # A moderator removed it after a report. Saving its form confirms it again.
    it "brings back a removed service with a new document of what was submitted, even unchanged" do
      service.remove!
      get edit_service_path(service)
      expect(response.body).to include("A moderator removed this service")

      expect { patch service_path(service), params: {service: {name: "Community lunch"}} }
        .to change(Document, :count).by(1)

      expect(service.reload).not_to be_removed
      expect(service.document.embedding).to be_present
      expect(Service.visible).to include(service)
    end

    it "shows the form again when the name is missing" do
      post services_path, params: {service: {name: ""}}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include("Name can&#39;t be blank")
    end

    it "shows a service and where it came from" do
      document = Source.form_entry_source.documents.create!(title: "Lunch row", content: "Lunch")
      service.back_with!(document, via: "import")
      service.update!(phone: "250-555-0100")

      get service_path(service)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Community lunch", "Our Place Society", "250-555-0100")
      expect(response.body).to include(%(href="#{document_path(document)}"))
    end

    it "confirms a service's details, saying when, how and by whom" do
      get service_path(service)
      expect(response.body).to include("Not confirmed yet")

      post confirm_service_path(service), params: {confirmation_method: "phone"}

      expect(response).to redirect_to(service_path(service))
      expect(service.reload).to have_attributes(confirmed_by: admin, confirmation_method: "phone")
      get service_path(service)
      expect(response.body).to include("by phone by services-admin@example.com")
    end

    it "signs off only the version that was checked, not one that replaced it meanwhile" do
      checked = service.document
      service.submit({hours: "Daily"}, by: nil)

      post confirm_service_path(service), params: {confirmation_method: "phone", document_id: checked.id}

      expect(flash[:alert]).to include("Its details changed while you were checking them")
      expect(service.reload.confirmation_method).to be_nil

      get service_path(service)
      expect(Nokogiri::HTML(response.body).at_css("input[name=document_id]")["value"]).to eq(service.document.id.to_s)
    end

    it "doesn't confirm without knowing how the details were checked" do
      ["guess", "upload", "form"].each do |how|
        post confirm_service_path(service), params: {confirmation_method: how}

        expect(flash[:alert]).to eq("Choose how you confirmed the details.")
        expect(service.reload.confirmed_at).to be_nil
      end
    end

    it "says when a moderator removed the service's row after a report" do
      document = Source.form_entry_source.documents.create!(title: "Lunch row", content: "Lunch")
      service.back_with!(document, via: "import")

      get service_path(service)
      expect(response.body).not_to include("Removed by a moderator")

      service.remove!
      get service_path(service)
      expect(response.body).to include("Removed by a moderator after a report")
      expect(response.body).to include(%(href="#{edit_service_path(service)}">Confirm details))
      expect(response.body).not_to include(confirm_service_path(service))
    end

    it "sends a removed service to its form rather than confirming it" do
      document = Source.form_entry_source.documents.create!(title: "Lunch row", content: "Lunch")
      service.back_with!(document, via: "import")
      service.remove!

      post confirm_service_path(service), params: {confirmation_method: "phone", document_id: document.id}

      expect(response).to redirect_to(edit_service_path(service))
      expect(service.reload.confirmed_at).to be_nil
      expect(service).to be_removed
    end

    it "lists details that have no field of their own" do
      service.update!(additional_details: {"languages" => ["English", "Punjabi"], "intake_steps" => {"referral" => false},
                                           "bring" => "", "referral_required" => false})

      get service_path(service)

      page = Nokogiri::HTML(response.body)
      expect(page.css("dt").map(&:text)).to include("Languages", "Intake steps", "Referral required")
      expect(page.css("dt").map(&:text)).not_to include("Bring")
      expect(page.text).to include("English, Punjabi", %("referral": false))
    end

    it "offers each of a service's additional details in its form, with a blank row for another" do
      service.update!(additional_details: {"Eligibility" => "Women", "referral_required" => false})

      get edit_service_path(service)

      page = Nokogiri::HTML(response.body)
      rows = page.css("[data-detail-rows-target=rows] input[name$='[key]']").map { |input| [input["value"].to_s, input.parent.parent.at_css("[name$='[value]']")["value"].to_s] }
      expect(rows).to eq([["Eligibility", "Women"], ["referral_required", "No"], ["", ""]])
    end

    # A person adds, changes and removes details, and what they left as it
    # was keeps its stored value, like a yes or no or a list from an import.
    it "saves the additional details as the form sends them" do
      service.update!(additional_details: {"Eligibility" => "Women", "languages" => ["English", "Punjabi"],
                                           "referral_required" => false, "Bring" => "A bowl"})

      patch service_path(service), params: {service: {additional_detail_rows: {
        "0" => {key: "Eligibility", value: "Women and children"},
        "1" => {key: "languages", value: "English, Punjabi"},
        "2" => {key: "referral_required", value: "No"},
        "3" => {key: "Bring", value: ""},
        "1700000000000" => {key: " Cost ", value: " Free "},
        "1700000000001" => {key: "", value: "No name"}
      }}}

      expect(service.reload.additional_details).to eq("Eligibility" => "Women and children", "languages" => ["English", "Punjabi"],
        "referral_required" => false, "Cost" => "Free")
      expect(service.document.content).to include("Cost: Free", "Eligibility: Women and children")
    end

    it "keeps the additional details when the form doesn't send them" do
      service.update!(additional_details: {"Eligibility" => "Women"})

      patch service_path(service), params: {service: {hours: "Noon"}}

      expect(service.reload.additional_details).to eq("Eligibility" => "Women")
    end

    it "updates a service" do
      patch service_path(service), params: {service: {organization_id: "", closed: "1"}}

      expect(response).to redirect_to(service_path(service))
      expect(service.reload.organization).to be_nil
      expect(service).to be_closed
    end

    it "deletes a service" do
      delete service_path(service)

      expect(response).to redirect_to(services_path)
      expect(Service.exists?(service.id)).to be(false)
    end
  end

  context "as a member of an organization" do
    let(:member) { User.create!(email: "services-org-member@example.com", password: "password123", organization: organization) }
    let(:other_organization) { Organization.create!(name: "Harbour Street Society") }
    let(:other_service) { Source.form_entry_source.services.create!(name: "Night shelter", organization: other_organization) }

    before { sign_in member }

    it "lists only their organization's services, in the same admin pages" do
      service
      other_service

      get services_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Community lunch", "Your organization")
      expect(response.body).not_to include("Night shelter", "Sources", "Moderation")
    end

    it "adds a service to their organization, whichever organization the request names" do
      post services_path, params: {service: {name: "Breakfast club", organization_id: other_organization.id}}

      expect(Service.find_by!(name: "Breakfast club").organization).to eq(organization)
    end

    it "edits their organization's services without moving them to another organization" do
      patch service_path(service), params: {service: {phone: "250-555-0199", organization_id: other_organization.id}}

      expect(service.reload).to have_attributes(phone: "250-555-0199", organization: organization)
    end

    it "deletes their organization's services" do
      delete service_path(service)

      expect(Service.exists?(service.id)).to be(false)
    end

    it "confirms their organization's services, but not others'" do
      post confirm_service_path(service), params: {confirmation_method: "in_person"}
      expect(service.reload).to have_attributes(confirmed_by: member, confirmation_method: "in_person")

      post confirm_service_path(other_service), params: {confirmation_method: "in_person"}
      expect(other_service.reload.confirmed_at).to be_nil
    end

    it "keeps them away from other organizations' services" do
      get service_path(other_service)
      expect(response).to redirect_to(root_path)

      patch service_path(other_service), params: {service: {name: "Taken"}}
      expect(other_service.reload.name).to eq("Night shelter")

      delete service_path(other_service)
      expect(Service.exists?(other_service.id)).to be(true)
    end

    it "names where an imported service came from without linking to admin-only pages" do
      source = Source.create!(name: "Victoria directory", source_type: "csv")
      row = source.documents.create!(title: "Lunch row", content: "Lunch")
      imported = backed_service(source.services, name: "Imported lunch", organization: organization, document: row)

      get service_path(imported)

      expect(response.body).to include("Lunch row", "Victoria directory")
      expect(response.body).not_to include(document_path(row), source_path(source))
    end

    it "closes an imported service rather than deleting it" do
      source = Source.create!(name: "Victoria directory", source_type: "csv")
      imported = backed_service(source.services, name: "Imported lunch", organization: organization,
        document: source.documents.create!(title: "Lunch row", content: "Lunch"))

      get service_path(imported)
      expect(response.body).to include("can't be deleted here").and include("mark it closed")
      expect(Nokogiri::HTML(response.body).css("button").map(&:text)).not_to include("Delete")

      delete service_path(imported)
      expect(Service.exists?(imported.id)).to be(true)

      patch service_path(imported), params: {service: {closed: "1"}}
      expect(imported.reload).to be_closed
    end
  end
end
