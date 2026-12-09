source "https://rubygems.org"
ruby "4.0.10"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.4", ">= 8.1.4.1"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use postgresql as the database for Active Record
gem "pg", "~> 1.7"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Bundle and transpile JavaScript [https://github.com/rails/jsbundling-rails]
gem "jsbundling-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
gem "jbuilder"
# Use Redis adapter to run Action Cable in production
gem "redis", ">= 4.0.1"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[windows jruby]

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
gem "image_processing", "~> 2.0", ">= 2.0.3"
gem "ruby-vips", "~> 2.3", require: false

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[mri windows], require: "debug/prelude"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false

  # Debugging
  gem "pry", "~> 0.16.1"
  gem "pry-rails"

  # HTTP stubbing for tests
  gem "webmock"

  # System testing
  gem "capybara"
  gem "selenium-webdriver"
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"

  gem "standard", ">= 1.35.1"

  gem "herb"

  gem "erb_lint"
end

group :staging, :production do
  gem "sentry-ruby"
  gem "sentry-rails"
end

gem "devise", "~> 5.0"

gem "pundit", "~> 2.5"

gem "rspec-rails", "~> 8.0"

gem "tailwindcss-rails", "~> 4.7"

gem "ruby_llm", "~> 2.1"

gem "neighbor", "~> 1.1"

# Render resource cards directly from saved data, without a browser or LLM.
gem "prawn", "~> 2.5"
gem "rqrcode_core", "~> 2.1"

group :test do
  gem "pdf-reader", "~> 2.15"

  # Splits spec files across parallel CI runners by recorded run time.
  gem "knapsack", "~> 4.0"
end

gem "dotenv-rails", groups: [:development, :test]

# Parses uploaded CSV sources. A bundled gem since Ruby 3.4, so it must be declared.
gem "csv", "~> 3.3"

# Durable Active Job backend stored in the app's Postgres database.
gem "solid_queue", "~> 1.7"
