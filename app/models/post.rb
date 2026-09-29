class Post < ApplicationRecord
  belongs_to :rotation_group, optional: true
  has_many :schedule_slots, dependent: :destroy
  # ★ 追加: rotation_group_posts(ポスト⇄ローテーショングループの中間テーブル)
  # への関連が無く、destroy時にこの行が残ったままFK制約違反
  # (ActiveRecord::InvalidForeignKey)になっていた。RotationGroup側には
  # 既にこの関連がある。
  has_many :rotation_group_posts, dependent: :destroy
  has_many :rotation_groups, through: :rotation_group_posts
  has_many :schedule_overrides, dependent: :destroy

  # rotation_type の定義
  # multi_post: グループ循環（同じグループコードのポスト間で交代）
  # single_post: 単独配置（1箇所を数名で順番に交代）
  # fixed: 固定配置（終日同じメンバーで固定）
  validates :rotation_type, presence: true, inclusion: { in: %w[multi_post single_post fixed] }

  # ★ 追加: 循環グループ以外に変更したら rotation_group_code は無条件でクリアする。
  # (単独交代フォームでは循環グループ選択欄自体を無効化して送信しないため、
  # ここでクリアしないと古いコードがDBに残り続け、rotation_type だけ見ずに
  # rotation_group_code の有無だけで循環グループ扱いしてしまう画面
  # 〈自動配置画面など〉で「単独に変えたのにまだ循環グループとして表示される」
  # という不整合になっていた)
  before_validation { self.rotation_group_code = nil unless rotation_type == "multi_post" }

  def rotation_type_text
    case rotation_type
    when "multi_post" then "🔄 循環グループ"
    when "single_post" then "👤 単独交代"
    when "fixed" then "📌 固定配置"
    else "未設定"
    end
  end
end
