# 時間割を作る単位になる現場。配置場所・グループ・出勤などは現場ごとに持つ
#
# ■ スタッフの評価の目安(現場ごと。スタッフの画面で変える)
# 評価 S〜D のうち A・B・C は、この現場で実際に出勤した日数で自動で決まる(くわしくは Staff の先頭)。
# - grade_b_days(既定 30日): 出勤日数がこの日数以上で「B 仕事にも慣れてきた」
# - grade_a_days(既定 90日): 出勤日数がこの日数以上で「A 一人前」
# - grade_drop_gap_days(既定 90日): 前の出勤からこの日数以上あいたら、自動の評価を1段下げる。
#   手で付けた人も含め、この日数以上あいて出勤した人には「久しぶり」の札を出す
# 現場の広さや覚えることの多さで変わるので、現場ごとに決められるようにしている。
#
# ■ 現場のルール(rules_text。空でよい・3000字まで)
# 休憩の取り方・無線の使い方・交代の声かけなど、この現場で全員が守る決まりを文章で書く。
# 「聞いていない」「前はこうだった」でスタッフ同士が揉めないよう、共有リンクの画面の上のほうで
# 誰でも読めるようにする(空なら共有リンクには出さない)。
# - 書く・直すのは、この現場を使えるログインした人(管理者と現場の責任者)。スタッフは読むだけ
# - 改行はそのまま出す。行頭の「・」「-」もそのまま見せるだけで、書式の変換はしない
# - 3000字まで: 箇条書きで30〜40項目ほど書ける長さ。これより長いと、朝の忙しいときに
#   スマホで読み切れず、ルールとして伝わらないので区切る
# - rules_updated_at: 文章を変えた日時。「最終更新：11月12日」としてスタッフにも見せ、
#   いつ変わったかで揉めないようにする(現場名などを変えても動かない)
# - rules_previous_text: 1つ前の文章。間違えて消したり書き換えたりしても、編集画面から戻せる
#
# ■ スタッフからの報告の受け付け(staff_reports_enabled。初めはオフ)
# オンのときだけ、スタッフが共有リンクの画面から責任者に報告を送れる。くわしくは StaffReport の先頭。
#
# ■ 休憩回しの範囲(shared_relief。既定は入。ROADMAP 2-16)
# - 入(標準): 現場全体で休憩をそろえる。余った人は休憩回しとして、コマの刻み(交代間隔・始業・終業)が
#   そろうローテーション・交代ありの配置の休憩に入る(交代ありの配置に専属の休憩回しは付けない)
# - 切: ローテーションごと・配置場所ごとに付ける。余った人をローテーションごと(交代ありの配置ごと)に配り、その中で休む。
#   NGペアの2人は、同じローテーションに(名札・休憩回しのどちらでも)入れない(作り手の決め 2026-12-01。
#   ローテーションの中で交代・休憩を回すので、同じローテーションにいれば一緒に組む時間が出るため。
#   StaffAllocator の先頭・RotationScheduleGenerator.distribute_relievers!)。入でも切でも、同じ配置場所には入れない
# くわしくは SharedReliefScheduler の先頭。変えると、次に時間割を作るときから使う(作った時間割は変わらない)
#
# ■ 現場の始業・終業(start_time・end_time。2026-11-28 作り手の声)
# ふだんの勤務の時間(例: 9:00〜18:00)。新しく作るローテーション・交代ありの配置・交代なしの配置の時刻は、
# この時間から始まる(RotationGroupsController#new・RotationGroup.for_post!)。そのあと個別に直せる。
# 現場の時間をあとで変えても、もう作ったローテーションの時刻は変えない(その日の時間割と食い違わないように)。
# ただし時間割は、ローテーションの時刻が現場より短くても、その時間にほかのローテーション(一日中の交代ありの配置も)が
# いなければ、現場の始業〜終業まで作る(作り手の決め 2026-12-11 案2・案D。RotationGroup#schedule_window)。
# 配置場所の「必要な時間」が空なら、そのローテーションの時間ずっと(Post の先頭)。
# 終業が始業以前なら翌日の終業(22:00〜06:00 は 22:00〜翌06:00。RotationGroup の夜勤と同じ決まり)。
# 空の現場(この決まりの前に作った現場)は、今までどおり 8:00〜17:00 で作る。
# 初めて使う人は、申し込みのあと「現場の登録」(SiteSetupsController)で、現場名と一緒に決める。
#
# ■ トラブル報告(法人プランだけ。くわしくは TroubleReport の先頭)
# 現場を消すと、その現場のトラブル報告・コメント・写真(ファイルも)が一緒に消える。
class Site < ApplicationRecord
  DEFAULT_START = "08:00"
  DEFAULT_END = "17:00"

  attribute :start_time, WallClockTime.new
  attribute :end_time, WallClockTime.new

  belongs_to :organization
  has_many :site_memberships, dependent: :destroy
  has_many :site_staffs, dependent: :destroy
  has_many :staffs, through: :site_staffs

  # 現場ごとのデータは default_scope で今の現場に絞られるので、消すときは
  # destroy_with_data! でこの現場に切り替えてから消す
  with_options dependent: :destroy do
    has_many :posts
    has_many :rotation_groups
    has_many :ng_pairs
    has_many :day_templates
    has_many :work_days
    has_many :work_histories
    # 写真のファイルも消すので、1件ずつ destroy する(コメントは報告と一緒に消える)
    has_many :trouble_reports
  end
  # 時間割の記録(ScheduleRecordDay)・変更の記録・その日のメモ。書き換えない記録なので、
  # 現場を消すときだけ、まとめて消す(記録が先、書き写しの印があと)
  with_options dependent: :delete_all do
    has_many :schedule_records
    has_many :schedule_record_days
    has_many :schedule_change_logs
    has_many :day_notes
    has_many :staff_reports
  end

  validates :name, presence: true
  validate :hours_both_or_none
  # 現場の登録(SiteSetupsController)では、始業・終業も入れてもらう
  validates :start_time, :end_time, presence: { message: "を入れてください" }, on: :setup

  RULES_MAX = 3000
  normalizes :rules_text, with: ->(text) { text.gsub("\r\n", "\n").strip.presence }
  validates :rules_text, length: { maximum: RULES_MAX, message: "は%{count}字までにしてください" }
  # 文章が変わったときだけ、最終更新の日時と1つ前の文章を残す
  before_save if: :will_save_change_to_rules_text? do
    self.rules_previous_text = rules_text_in_database
    self.rules_updated_at = Time.current
  end
  # スタッフ一覧の既定の並び順
  validates :staff_sort, inclusion: { in: StaffListOrder::KEYS.keys }
  validates :grade_b_days, :grade_a_days,
    numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 3650 }
  # 短すぎると、少し休んだだけで評価が下がるので、1週間より短くはしない
  validates :grade_drop_gap_days,
    numericality: { only_integer: true, greater_than_or_equal_to: 7, less_than_or_equal_to: 3650,
                    message: "は7日から3650日の間で入れてください" }
  validate do
    if grade_b_days.present? && grade_a_days.present? && grade_b_days >= grade_a_days
      errors.add(:base, "「A」の日数は、「B」の日数より多くしてください")
    end
  end

  # 現場と、その中のデータ(配置場所・時間割・出勤など)をすべて消す。会社の名簿のスタッフは残す
  def destroy_with_data!
    Current.set(site: self) { destroy! }
  end

  # 始業・終業を決めた現場か
  def hours_set? = start_time.present? && end_time.present?

  # 新しく作るローテーションの始業・終業(決めていない現場は 8:00〜17:00)
  def default_start_time = start_time || Time.zone.parse(DEFAULT_START)
  def default_end_time = end_time || Time.zone.parse(DEFAULT_END)

  # 「09:00〜18:00」「22:00〜翌06:00」(決めていない現場は 8:00〜17:00)
  def hours_label = RotationGroup.new(start_time: default_start_time, end_time: default_end_time).hours_label

  private

  def hours_both_or_none
    return if start_time.present? == end_time.present?

    errors.add(:base, "始業と終業は、両方とも入れてください（決めないなら両方とも空にします）")
  end
end
