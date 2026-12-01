require "rails_helper"

RSpec.describe "Services", type: :system do
  let(:admin) { User.create!(email: "services-system-admin@example.com", password: "password123", admin: true) }
  let(:service) do
    backed_service(Source.form_entry_source.services, name: "Community lunch", additional_details: {"Eligibility" => "Women"},
      document: Source.form_entry_source.documents.create!(title: "Community lunch", content: "Name: Community lunch"))
  end

  before do
    driven_by(:selenium_chrome_headless)
    allow(ContentPipeline::Embedder).to receive(:embed).and_return([1.0] + Array.new(1535, 0.0))
    login_as(admin, scope: :user)
  end

  it "adds, changes and removes a service's additional details from its form" do
    visit edit_service_path(service)

    expect(page).to have_field("Detail", with: "Eligibility")
    click_button "Add a detail"
    details = all("input[name$='[key]']")
    answers = all("input[name$='[value]']")
    expect(details.size).to eq(3)
    expect(page.evaluate_script("document.activeElement.id")).to eq(details.last[:id])

    answers[0].fill_in(with: "")
    details[1].fill_in(with: "Cost")
    answers[1].fill_in(with: "Free")
    details[2].fill_in(with: "Languages")
    answers[2].fill_in(with: "English, French")
    click_button "Update service"

    expect(page).to have_css("dt", text: "Cost")
    expect(page).to have_css("dd", text: "English, French")
    expect(page).to have_no_css("dt", text: "Eligibility")
    expect(service.reload.additional_details).to eq("Cost" => "Free", "Languages" => "English, French")
  end
end
