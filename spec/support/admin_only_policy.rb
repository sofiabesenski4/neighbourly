# Admins may take each of the given actions on `record`. A signed in user who
# is not an admin, and a visitor with no account, may take none of them and
# find no records.
RSpec.shared_examples "an admin-only policy" do |actions|
  let(:admin) { User.create!(email: "admin@example.com", password: "password123", admin: true) }
  let(:regular_user) { User.create!(email: "user@example.com", password: "password123") }

  it "lets only admins #{actions.to_sentence}" do
    aggregate_failures do
      actions.each do |action|
        expect(described_class.new(admin, record).public_send(:"#{action}?")).to be_truthy, "admin can't #{action}"
        [regular_user, nil].each do |user|
          expect(described_class.new(user, record).public_send(:"#{action}?")).to be_falsey, "#{user.inspect} can #{action}"
        end
      end
    end
  end

  it "finds no records for anyone but admins" do
    [regular_user, nil].each do |user|
      expect(described_class::Scope.new(user, record.class).resolve).to be_empty
    end
  end
end
