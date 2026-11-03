class Post < ApplicationRecord
  include SiteScoped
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
  # ★ 追加: 必要な資格と有資格者の人数
  has_many :post_qualification_requirements, dependent: :destroy
  has_many :day_template_posts, dependent: :destroy
  accepts_nested_attributes_for :post_qualification_requirements, allow_destroy: true,
    reject_if: ->(attrs) { attrs["qualification_id"].blank? && attrs["id"].blank? }

  # 🆕 例外専用の配置場所（普段のローテーションには含めず、時間割マトリクスの
  # ScheduleOverride機能から特定のスタッフ・時間帯にだけ差し込むためだけに
  # 存在するポスト）。call_grouped_by_code や自動配置画面の対象からは除外する。
  scope :for_rotation, -> { where(exception_only: false) }

  # 🆕 指定日に「本日必要」として有効化されているポストだけを対象にする。
  # スタッフの Staff.attending_on と同じ考え方で、配置場所の「登録」と
  # 「その日実際に必要かどうか」を分離するために使う。
  scope :active_on, ->(date = Current.work_date) { where(id: PostActivation.where(active_date: date).select(:post_id)) }

  # ★ 追加: 指定日にこのポストが「本日必要」として有効化されているか
  def active_on?(date = Current.work_date)
    post_activations.exists?(active_date: date)
  end

  # rotation_type の定義
  # multi_post: グループ循環（同じグループコードのポスト間で交代）
  # single_post: 単独配置（1箇所を数名で順番に交代）
  # fixed: 固定配置（終日同じメンバーで固定）
  normalizes :name, with: ->(name) { name.strip }
  validates :name, presence: true
  # 空のまま保存されると自動配置が止まっていた。新しく作るときは1名を入れておく
  attribute :required_count, :integer, default: 1
  validate { errors.add(:base, "必要人数は1名以上で入れてください") unless required_count.to_i.positive? }
  validates :rotation_type, inclusion: { in: %w[multi_post single_post fixed], message: "を選んでください" }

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

  # ★ 追加: 本日使用中の循環パターンを切り替える(rotation_group_codeが
  # 変わる)とき、切り替え前のパターンがまだ候補(PostRotationOption)として
  # 明示的に登録されていなければ、ここで登録しておく。
  #
  # これをしないと、「元々multi_post/パターンAだったポストが、候補登録
  # (post_rotation_options)を経ずにパターンBへ直接切り替わった」場合に、
  # パターンAはこのポストのどこにも記録が残らなくなる(配置場所一覧の
  # グループ分けは post_rotation_options ＋ 現在のrotation_group_codeだけを
  # 見ているため)。切り替えた瞬間にパターンAが配置場所一覧から消えて
  # しまい、「パターンを切り替えたら元のパターンが消えた」ように見える
  # 不具合の原因だった。
  before_save :preserve_previous_pattern_as_candidate, if: :will_save_change_to_rotation_group_code?

  def rotation_type_text
    case rotation_type
    when "multi_post" then "🔄 循環グループ"
    when "single_post" then "👤 単独交代"
    when "fixed" then "📌 固定配置"
    else "未設定"
    end
  end

  private

  def preserve_previous_pattern_as_candidate
    old_type = rotation_type_was
    old_code = rotation_group_code_was
    return unless old_type == "multi_post" && old_code.present?

    post_rotation_options.find_or_create_by!(rotation_type: "multi_post", group_code: old_code)
  end
end
