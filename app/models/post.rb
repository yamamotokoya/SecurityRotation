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
  has_many :post_activations, dependent: :destroy
  has_many :post_rotation_options, dependent: :destroy
  accepts_nested_attributes_for :post_rotation_options, allow_destroy: true, reject_if: :all_blank

  # 🆕 例外専用の配置場所（普段のローテーションには含めず、時間割マトリクスの
  # ScheduleOverride機能から特定のスタッフ・時間帯にだけ差し込むためだけに
  # 存在するポスト）。call_grouped_by_code や自動配置画面の対象からは除外する。
  scope :for_rotation, -> { where(exception_only: false) }

  # 🆕 指定日に「本日必要」として有効化されているポストだけを対象にする。
  # スタッフの Staff.attending_on と同じ考え方で、配置場所の「登録」と
  # 「その日実際に必要かどうか」を分離するために使う。
  scope :active_on, ->(date = Date.current) { where(id: PostActivation.where(active_date: date).select(:post_id)) }

  # ★ 追加: 指定日にこのポストが「本日必要」として有効化されているか
  def active_on?(date = Date.current)
    post_activations.exists?(active_date: date)
  end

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

  # 🆕 例外専用ポストは通常のローテーション設定を持たない（画面上も
  # 選択肢を隠す）ため、有効な既定値を強制しておく
  before_validation do
    if exception_only?
      self.rotation_type = "single_post"
      self.rotation_group_code = nil
    end
  end

  def rotation_type_text
    case rotation_type
    when "multi_post" then "🔄 循環グループ"
    when "single_post" then "👤 単独交代"
    when "fixed" then "📌 固定配置"
    else "未設定"
    end
  end
end
