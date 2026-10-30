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
  User.find_or_create_by!(email_address: "dev-admin@example.com") do |user|
    user.password = "devpassword123"
  end

  posts = [
    { name: "正門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "正門・東口" },
    { name: "東口", required_count: 1, rotation_type: "multi_post", rotation_group_code: "正門・東口" },
    { name: "駐車場", required_count: 1, rotation_type: "single_post" },
    { name: "モニター室", required_count: 1, rotation_type: "fixed" }
  ].map do |attrs|
    Post.find_or_create_by!(name: attrs[:name]) { |post| post.assign_attributes(attrs) }
  end

  staffs = [
    [ "D001", "佐藤 一郎", "社員" ], [ "D002", "鈴木 花子", "社員" ], [ "D003", "高橋 健", "アルバイト" ],
    [ "D004", "田中 美咲", "アルバイト" ], [ "D005", "伊藤 大輔", "アルバイト" ], [ "D006", "渡辺 さくら", "アルバイト" ],
    [ "D007", "山本 翔", "アルバイト" ]
  ].map do |number, name, type|
    Staff.find_or_create_by!(employee_number: number) { |staff| staff.assign_attributes(name: name, staff_type: type) }
  end

  [ Date.current, Date.current.tomorrow ].each do |date|
    posts.each { |post| post.post_activations.find_or_create_by!(active_date: date) }
  end
  staffs.first(6).each { |staff| staff.work_histories.find_or_create_by!(work_date: Date.current) }
  staffs.last(5).each { |staff| staff.work_histories.find_or_create_by!(work_date: Date.current.tomorrow) }

  # ★ 追加(フェーズ2): 資格と、モニター室に必要な有資格者、ひな形
  license = Qualification.find_or_create_by!(name: "施設警備2級")
  Qualification.find_or_create_by!(name: "交通誘導2級")
  [ staffs[0], staffs[3] ].each { |staff| staff.staff_qualifications.find_or_create_by!(qualification: license) }
  posts.last.post_qualification_requirements.find_or_create_by!(qualification: license) { |req| req.required_count = 1 }
  DayTemplate.find_or_create_by!(name: "平日") { |template| template.post_ids = posts.map(&:id) }
  DayTemplate.find_or_create_by!(name: "駐車場なし") { |template| template.post_ids = posts.reject { |p| p.name == "駐車場" }.map(&:id) }
end
