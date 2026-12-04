source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.3"
# エラーメッセージなど Rails の標準の文言を日本語にする
gem "rails-i18n", "~> 8.0"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use sqlite3 as the database for Active Record
gem "sqlite3", ">= 2.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
gem "jbuilder"

# Claude API - 名簿写真からのスタッフ情報読み取り(AI-OCR)に使用
gem "anthropic"
gem "base64"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Use the database-backed adapters for Rails.cache, Active Job, and Action Cable
gem "solid_cache"
gem "solid_queue"
gem "solid_cable"

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Deploy this application anywhere as a Docker container [https://kamal-deploy.org]
gem "kamal", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
gem "image_processing", "~> 2.0", ">= 2.0.3"
# トラブル報告の写真を縮める(TroublePhoto が require "vips" で使う)。image_processing 2 からは自動で入らないので明示する。libvips の無い手元でも起動できるよう、読み込みは使うときだけ
gem "ruby-vips", "~> 2.2", require: false

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # .envファイルからANTHROPIC_API_KEYなどを読み込む(本番では実際の環境変数を使用)
  gem "dotenv-rails"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"
  # 送ったメールを /letter_opener で見る(実際には送らない)
  gem "letter_opener_web"
end

group :test do
  # Use system testing [https://guides.rubyonrails.org/testing.html#system-testing]
  gem "capybara"
  gem "selenium-webdriver"
  # 無料のひな形(xlsx)の中身をテストで確かめる。selenium-webdriver が使っている版をそのまま使う
  gem "rubyzip", require: false

  # minitest 6 で Mock/stub が切り出されたため、外部サービス(Claude API)呼び出しの
  # スタブ用に追加
  gem "minitest-mock"
end

gem "csv"

# 月額の支払い(Stripe Checkout・カスタマーポータル・Webhook)
gem "stripe"

# json は 2.x のまま安全な版にとどめる(2026-12-04。3.x は大きな変更のため、上げるときは別に確かめる)
gem "json", "~> 2.21", ">= 2.21.2"
