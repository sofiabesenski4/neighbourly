require "rails_helper"

RSpec.describe "Sources", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:admin) { User.create!(email: "admin@example.com", password: "password123", password_confirmation: "password123", admin: true) }

  before { sign_in admin }

  it "asks for a file when the upload arrives as plain text" do
    expect {
      post sources_path, params: {source: {name: "Drop-in Centres", source_type: "csv", file: "not a file"}}
    }.not_to change(Source, :count)

    expect(response).to have_http_status(:unprocessable_entity)
  end
end
