# 配置場所(持ち場)。
#
# ■ 配置場所の条件(自動配置で守ること。以前の「目標スコア」の代わり)
# - important(重要な配置場所): 評価が D(要注意人物)の人を自動配置で入れない。
#   班で回す配置場所は班の全員が班のすべての持ち場を交代で回るので、重要な配置場所を1つでも
#   含む班は、班全体を重要として扱う。重要な配置場所には S → A → B → C の順に人を置く。
#   手で動かして D の人が入ったときは、配置の画面で知らせる。
# - min_a_count(A以上が◯人は必要。既定 0): 評価が S か A の人を、この人数ぶん先に入れる。
#   必要人数より多くはできない。自動で配置するときの人数で、休憩や交代で一時的に下回ることはある。
# どちらの条件も付けていなくても、2人以上の配置場所を C(新人)だけ・その場所が初めての人だけで
# 組ませないようにする(StaffAllocator)。
# posts.min_score(以前の目標スコア)は引き継ぎのために残しているだけで、使わない。
#
# ■ スタッフ向けの説明(staff_guide。空でよい・500字まで)
# 応援で初めて来たスタッフが、自分の持ち場で何をするかを自分のスマホで確かめるための文。
# 共有リンク(ログイン不要)の時間割で、配置場所の名前を押すと開く。配置・時間割の画面でも開ける。
# 共有リンクを知っている人は誰でも読めるので、外に出て困ることは書かない(入力欄に注意書きを出す)。
# 改行はそのまま出し、HTML は文字として出す。印刷には出さない。
# 備考(notes)は責任者向けのメモで、スタッフには見せない(共有ページに出さない)。
#
# ■ 負担度(burden。任意・1〜3 の 0.5刻み。空は「1(普通)」として数える)
# 立ちっぱなし・人の流れが多いなど、きつい配置場所を数字で見える形にしたいユーザー向けの設定。
# 表示はドクロの印(最大3つ)で、配置場所の画面と自動配置の画面の配置場所のところだけに出す
# (時間割の画面・共有リンク〈スタッフ〉には出さない)。
# 2以上(HEAVY_BURDEN)を「負担度の高い配置場所」とし、責任者向けの「休憩が少なめの人」の一覧
# (RestHistory)で、直近の出勤で何コマ入ったかを数える。
# 今は知らせるだけで、時間割の自動生成(配置・休憩回し)には使わない(ROADMAP 2-13 の第1段階)。
#
# ■ 基本の配置場所(base_post。既定 false。ROADMAP 2-14)
# 毎日使う配置場所の印。その日の「必要」をまだ決めていない日は、基本の配置場所を
# 「必要」として扱う(書き込むのは、その日の必要の一覧を初めて読むとき。PostActivation の先頭)。
# 例外専用の配置場所は対象にしない。
#
# ■ 休憩に入る休憩回し(relief_rotation_group。交代ありの配置だけ。空は「現場全体」。ROADMAP 2-16 の2)
# この配置場所の休憩に、どの休憩回しが入るか。「現場全体」(空・既定)か、同じ現場のローテーション
# (複数の配置場所を回るもの)から選ぶ。選ぶと、そのローテーションの休憩回しだけが入る
# (計算の決まりは SharedReliefScheduler の先頭)。交代ありの配置でなくなったら空に戻す。
# ローテーションを消すと空(現場全体)に戻る(RotationGroup の relief_posts。データベースでも on_delete: nullify)
class Post < ApplicationRecord
  include SiteScoped
  include DemoLimited
  demo_limit 20, "配置場所", "か所"
  belongs_to :rotation_group, optional: true
  belongs_to :relief_rotation_group, class_name: "RotationGroup", optional: true, inverse_of: :relief_posts
  # 消す前に、まだ記録になっていない日のコマを記録へ先に残す(ScheduleRecordDay の先頭)。
  # コマを消す dependent より先に動かす
  before_destroy :preserve_unrecorded_slots, prepend: true
  has_many :schedule_slots, dependent: :destroy
  # ★ 追加: rotation_group_posts(ポスト⇄ローテーショングループの中間テーブル)
  # への関連が無く、destroy時にこの行が残ったままFK制約違反
  # (ActiveRecord::InvalidForeignKey)になっていた。RotationGroup側には
  # 既にこの関連がある。
  has_many :rotation_group_posts, dependent: :destroy
  has_many :rotation_groups, through: :rotation_group_posts
  has_many :schedule_overrides, dependent: :destroy
  has_many :post_activations, dependent: :destroy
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
  # まだ決めていない日は、先に基本の配置場所を「必要」にしてから読む(PostActivation.fill_base_posts_on!)
  scope :active_on, lambda { |date = Current.work_date|
    PostActivation.fill_base_posts_on!(date)
    activated_on(date)
  }

  # その日に「必要」と書いてある配置場所だけを読む(基本の配置場所を埋めない。書き込まない)。
  # 見るだけの画面(ログインなしの共有リンクの並べ替えなど)で使う
  scope :activated_on, ->(date = Current.work_date) { where(id: PostActivation.where(active_date: date).select(:post_id)) }

  # 基本の配置場所(例外専用は除く)
  scope :base_posts, -> { where(base_post: true, exception_only: false) }

  # ★ 追加: 指定日にこのポストが「本日必要」として有効化されているか
  # その日の「必要」を先に読んであれば(includes(:post_activations))、それで見る(配置場所ごとに問い合わせない)。
  # 先に読むときは、まだ決めていない日の分を埋めてから読むこと(PostsController#index のように
  # PostActivation.fill_base_posts_on! を先に呼ぶ。Post.active_on で絞ってから読むときは埋まっている)
  def active_on?(date = Current.work_date)
    PostActivation.fill_base_posts_on!(date)
    return post_activations.any? { |activation| activation.active_date == date } if post_activations.loaded?

    post_activations.exists?(active_date: date)
  end

  # rotation_type の定義
  # multi_post: グループ循環（同じグループコードのポスト間で交代）
  # single_post: 単独配置（1箇所を数名で順番に交代）
  # fixed: 固定配置（終日同じメンバーで固定）
  normalizes :name, with: ->(name) { name.strip }
  validates :name, presence: true
  STAFF_GUIDE_MAX = 500
  normalizes :staff_guide, with: ->(text) { text.gsub("\r\n", "\n").strip.presence }
  validates :staff_guide, length: { maximum: STAFF_GUIDE_MAX, message: "は%{count}字までにしてください" }
  # 空のまま保存されると自動配置が止まっていた。新しく作るときは1名を入れておく
  attribute :required_count, :integer, default: 1
  validate { errors.add(:base, "必要人数は1名以上で入れてください") unless required_count.to_i.positive? }
  validates :min_a_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validate do
    if min_a_count.to_i > required_count.to_i && required_count.to_i.positive?
      errors.add(:base, "「A以上」の人数は、必要人数（#{required_count}名）までにしてください")
    end
  end
  BURDENS = [ 1, 1.5, 2, 2.5, 3 ].map { |value| BigDecimal(value.to_s) }.freeze
  HEAVY_BURDEN = 2
  validates :burden, inclusion: { in: BURDENS, message: "は1〜3の0.5刻みで入れてください" }, allow_nil: true

  # 計算に使う負担度。設定していない配置場所は1(普通)
  def burden_value = burden || BigDecimal(1)

  # 負担度の高い配置場所(2以上)か
  def heavy_burden? = burden_value >= HEAVY_BURDEN

  validates :rotation_type, inclusion: { in: %w[multi_post single_post fixed], message: "を選んでください" }

  # ★ 追加: 循環グループ以外に変更したら rotation_group_code は無条件でクリアする。
  # (交代ありの配置フォームでは循環グループ選択欄自体を無効化して送信しないため、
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

  # 休憩に入る休憩回しは、交代ありの配置だけで使う(例外専用・ほかの型に変えたら空に戻す)
  before_validation { self.relief_rotation_group_id = nil unless rotation_type == "single_post" && !exception_only? }
  RELIEF_SCOPE_ERROR = "休憩に入る休憩回しは、この現場のローテーションから選んでください".freeze
  validate do
    next if relief_rotation_group_id.nil?

    group = RotationGroup.unscoped.find_by(id: relief_rotation_group_id)
    errors.add(:base, RELIEF_SCOPE_ERROR) unless group&.multi_post? && group.site_id == site_id
  end

  RELIEF_SITE_WIDE = "現場全体".freeze
  # 休憩に入る休憩回しの選択肢([[表示, ローテーションID], ...]。先頭は「現場全体」(nil))。今の現場のローテーションだけ
  def self.relief_rotation_choices
    [ [ RELIEF_SITE_WIDE, nil ] ] + RotationGroup.multi_post.order(:name).map { |group| [ "#{group.name}ローテーション", group.id ] }
  end

  # 休憩に入る休憩回しの書き方(「現場全体」「西園ローテーション」)
  def relief_label = relief_rotation_group ? "#{relief_rotation_group.name}ローテーション" : RELIEF_SITE_WIDE

  # 循環グループに入っているか。出し入れは循環グループの画面で行う。
  # 入っていても、日によっては交代ありの配置として使える(その日の PostActivation#solo)
  def in_cycle? = rotation_type == "multi_post" && rotation_group_code.present?

  # その日、循環グループに入ったまま交代ありの配置として使うか
  def solo_on?(date = Current.work_date)
    in_cycle? && post_activations.find { |activation| activation.active_date == date }&.solo? || false
  end

  # その日に回る循環グループ名(単独で使う日や、グループに入っていなければ nil)
  def cycle_code_on(date = Current.work_date) = (rotation_group_code if in_cycle? && !solo_on?(date))

  # その日の型。循環グループに入っていても、単独で使う日は交代ありの配置
  def rotation_type_on(date = Current.work_date) = solo_on?(date) ? "single_post" : rotation_type

  def cycle_group = (RotationGroup.multi_post.find_by(name: rotation_group_code) if in_cycle?)

  # 配置場所の条件を短く(一覧・配置のカードで使う)。条件がなければ nil
  def condition_text
    parts = []
    parts << "重要" if important?
    parts << "A以上#{min_a_count}人" if min_a_count.to_i.positive?
    parts.join("・").presence
  end

  def rotation_type_text
    case rotation_type
    when "multi_post" then "ローテーションで回す"
    when "single_post" then "交代ありの配置"
    when "fixed" then "交代なしの配置"
    else "未設定"
    end
  end

  private

  def preserve_unrecorded_slots
    ScheduleRecorder.preserve!(schedule_slots) unless destroyed_by_association&.active_record.in?([ Site, Organization ])
  end
end
