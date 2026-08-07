class Post < ApplicationRecord
  belongs_to :rotation_group, optional: true
  has_many :schedule_slots, dependent: :destroy

  # rotation_type の定義
  # multi_post: グループ循環（同じグループコードのポスト間で交代）
  # single_post: 単独配置（1箇所を数名で順番に交代）
  # fixed: 固定配置（終日同じメンバーで固定）
  validates :rotation_type, presence: true, inclusion: { in: %w[multi_post single_post fixed] }

  def rotation_type_text
    case rotation_type
    when "multi_post" then "🔄 循環グループ"
    when "single_post" then "👤 単独交代"
    when "fixed" then "📌 固定配置"
    else "未設定"
    end
  end
end