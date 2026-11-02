# This file should ensure the existence of records required to run the application in every environment (production,
# development, test). The code here should be idempotent so that it can be executed at any point in every environment.
# The data can then be loaded with the bin/rails db:seed command (or created alongside the database with db:setup).
#
# Example:
#
#   ["Action", "Comedy", "Drama", "Horror"].each do |genre_name|
#     MovieGenre.find_or_create_by!(name: genre_name)
#   end

# ★ 追加: 開発環境用のデモデータ(ログイン用の管理者・配置場所・スタッフ・
# 今日と明日の出勤/必要設定・資格・ひな形)。本番では作らない。
#   bin/rails db:seed
# ログイン: dev-admin@example.com / devpassword123
if Rails.env.development?
  organization = Organization.first || Organization.create!(name: "デモ警備")
  site = organization.sites.first || organization.sites.create!(name: "デモ現場")
  User.find_or_create_by!(email_address: "dev-admin@example.com") do |user|
    user.password = "devpassword123"
    user.organization = organization
    user.role = "admin"
  end

  # 配置場所・スタッフ・資格・ひな形と、今日と明日の出勤/必要設定
  Current.set(site:) { SampleData.load!(Date.current, force: true) }
end
