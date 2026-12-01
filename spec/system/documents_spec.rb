require "rails_helper"

RSpec.describe "Documents", type: :system do
  before do
    driven_by(:rack_test)
    allow(ContentPipeline::Embedder).to receive(:embed).and_return(Array.new(1536, 0.0))
    login_as(admin, scope: :user)
  end

  let(:admin) { User.create!(email: "admin@example.com", password: "password123", admin: true) }

  # Changing a service through its form leaves a record of each version.
  it "keeps each submitted version of a service as a document, linked from the service" do
    visit new_service_path
    fill_in "Service name", with: "Lantern House"
    fill_in "Hours of operation", with: "24/7"
    click_button "Create service"

    click_link "Edit"
    fill_in "Hours of operation", with: "Daily 8am-8pm"
    click_button "Update service"

    within("#supporting_documents_heading + p + ol") do
      expect(page).to have_css("li", count: 2)
      expect(page).to have_content("Current")
      expect(page).to have_content("Replaced")
    end

    first("#supporting_documents_heading + p + ol li a", text: "Lantern House").click
    expect(page).to have_content("Hours: Daily 8am-8pm")
    expect(page).to have_content("Submitted through a form by admin@example.com")
    expect(page).not_to have_button("Delete")
  end
end
