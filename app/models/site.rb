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
# ■ 勤務を分ける(site_shifts。くわしくは SiteShift の先頭。2026-12-11)
# 勤務が2つ以上の現場が「勤務を分けた現場」(split_shifts?)。勤務の無い現場・1つだけの現場は今までどおり。
# - 使用中の現場をあとで分けたとき: 今日以降の、勤務の無いローテーションのまだ済んでいない時間割は使わなくなるので消す
#   (画面で数を見せて確かめてから。split_impact・clear_unsplit_schedules!)
# - 戻したとき(勤務を1つ以下にした): 最初の勤務のローテーションの設定を元へ戻してから(RotationGroup.restore_from_first_shift!)、勤務ごとのローテーションの写しを消し(コマは記録へ先に残す)、出勤は勤務が空の出勤として残す
#   (unsplit!。勤務を消すと SiteShift が呼ぶ)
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
    # 日の行も勤務の行も(WorkDay の先頭。今の勤務の絞り込みを外す)
    has_many :work_days, -> { unscope(where: :site_shift_id) }
    has_many :work_histories
    # 写真のファイルも消すので、1件ずつ destroy する(コメントは報告と一緒に消える)
    has_many :trouble_reports
    # ローテーション・名札の配置・出勤が勤務を指すので、それらのあとに消す
    has_many :site_shifts, -> { order(:position, :id) }, inverse_of: :site
  end
  accepts_nested_attributes_for :site_shifts, allow_destroy: true
  validate :site_shifts_within_max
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
  # (勤務の絞り込みも外して、全部の勤務の分を消す)
  def destroy_with_data!
    Current.set(site: self, site_shift: nil) { destroy! }
  end

  # 始業・終業を決めた現場か
  def hours_set? = start_time.present? && end_time.present?

  # 新しく作るローテーションの始業・終業(決めていない現場は 8:00〜17:00)
  def default_start_time = start_time || Time.zone.parse(DEFAULT_START)
  def default_end_time = end_time || Time.zone.parse(DEFAULT_END)

  # 「09:00〜18:00」「22:00〜翌06:00」(決めていない現場は 8:00〜17:00)
  def hours_label = RotationGroup.new(start_time: default_start_time, end_time: default_end_time).hours_label

  # 始業から終業までの分(決めていない現場は 8:00〜17:00 の9時間)。9時間を超えたら「勤務を分けますか？」と案内する
  def hours_minutes
    from = ShiftClock.minutes(default_start_time)
    to = ShiftClock.minutes(default_end_time)
    to += ShiftClock::DAY_MINUTES if to <= from
    to - from
  end

  # 勤務を分ける案内を出す長さ(作り手の決め 2026-12-11)
  SPLIT_GUIDE_MINUTES = 9 * 60
  def suggest_split? = hours_set? && hours_minutes > SPLIT_GUIDE_MINUTES && !split_shifts?

  # 勤務を分けた現場か(勤務が2つ以上。SiteShift の先頭)
  def split_shifts? = shift_list.size >= 2

  # この現場の勤務(並び順)。今の現場の絞り込み(SiteScoped)を通さずに読むので、会社の設定でほかの現場の行を見ても使える
  def shift_list = SiteShift.unscoped.where(site_id: id).order(:position, :id).to_a

  # 分けたら消える時間割(先頭の「勤務を分ける」)。今日以降の、勤務の無いローテーションの、まだ済んでいない日の
  # { dates: [日付, ...], slots: コマの数 }
  def split_impact(from: Date.current)
    slots = unsplit_slots(from)
    { dates: slots.distinct.pluck(:work_date).sort, slots: slots.count }
  end

  # 分けたら消える時間割を消す(split_impact の分。コマ・その日のメンバー・時間割のマスの変更)。消したコマの数を返す。
  # 今日の分も消す(分けたあとの今日は勤務の写しで作り直すので、元の時間割は画面にもう出ない)。
  # 昼に分けても午前の動きが残るよう、今日の分は消す前に記録へ残す(ScheduleRecorder.preserve!。明日以降は残さない)
  def clear_unsplit_schedules!(from: Date.current)
    slots = unsplit_slots(from)
    dates = slots.distinct.pluck(:work_date)
    return 0 if dates.empty?

    groups = RotationGroup.unscoped.where(site_id: id, site_shift_id: nil).select(:id)
    transaction do
      ScheduleRecorder.preserve!(slots)
      count = slots.delete_all
      RotationGroupStaff.unscoped.where(rotation_group_id: groups, work_date: dates).delete_all
      ScheduleOverride.unscoped.where(rotation_group_id: groups, work_date: dates).delete_all
      count
    end
  end

  # 分けていない現場に戻す(勤務が1つ以下になったとき。先頭の「勤務を分ける」)。
  # 勤務ごとのローテーションの写しを消し(コマは記録へ先に残す)、勤務ごとの名札の配置を消し、出勤は勤務を空にして残す
  def unsplit!
    transaction do
      # 写しを消す前に、最初の勤務の交代の間隔・ローテーション順・例外ルールを元へ戻す(作り手の決め 3。RotationGroup の先頭)
      RotationGroup.restore_from_first_shift!(self)
      SiteShift.unscoped.where(site_id: id).find_each do |shift|
        Current.set(site: self, site_shift: shift) { shift.rotation_groups.find_each(&:destroy!) }
      end
      WorkDay.unscoped.where(site_id: id).where.not(site_shift_id: nil).delete_all
      # 配置場所の必要な勤務も消す(分けていない現場では見ない。Post の先頭の「必要な勤務」)
      PostSiteShift.unscoped.where(site_shift_id: SiteShift.unscoped.where(site_id: id).select(:id)).delete_all
      SiteShift.release_histories!(WorkHistory.unscoped.where(site_id: id).where.not(site_shift_id: nil))
    end
  end

  # 時間が重なる2つの勤務に入っている人の知らせ(勤務の時刻を変えたあと、画面に出す。止めない)。
  # 出勤を付けるときは重なる勤務に入れない(Staff#attend_on!)が、あとで勤務の時刻を変えると重なることがある。
  # from 以降の日を見る(前の日の夜勤と重なる今日の早番も)。
  # 「「早川」さん: 12月13日の早番（06:00〜15:00）と遅番（14:00〜23:00）の時間が重なっています」の一覧
  # (前の日の夜勤と重なるときは「12月12日の夜勤（…）と12月13日の早番（…）」)
  def shift_overlap_notices(from: Date.current)
    shifts = shift_list.index_by(&:id)
    rows = WorkHistory.unscoped.where(site_id: id, site_shift_id: shifts.keys, work_date: (from - 1)..)
                      .where.not(staff_id: nil).includes(:staff).order(:work_date, :id).to_a
    rows.group_by(&:staff_id).flat_map do |_, list|
      list.combination(2).filter_map do |a, b|
        offset = (b.work_date - a.work_date).to_i
        next if offset > 1 || b.work_date < from
        next unless shifts[a.site_shift_id].overlaps?(shifts[b.site_shift_id], day_offset: offset)

        first, second = shifts.values_at(a.site_shift_id, b.site_shift_id)
        day = ->(date) { "#{date.month}月#{date.day}日" }
        pair = if offset.zero?
          "#{day.(b.work_date)}の#{first.name}（#{first.hours_label}）と#{second.name}（#{second.hours_label}）"
        else
          "#{day.(a.work_date)}の#{first.name}（#{first.hours_label}）と#{day.(b.work_date)}の#{second.name}（#{second.hours_label}）"
        end
        "「#{a.staff.name}」さん: #{pair}の時間が重なっています"
      end
    end
  end

  private

  def site_shifts_within_max
    return unless site_shifts.loaded? || site_shifts.target.any?

    kept = site_shifts.reject(&:marked_for_destruction?)
    errors.add(:base, "勤務は#{SiteShift::MAX}つまでです") if kept.size > SiteShift::MAX
  end

  # 今日以降の、勤務の無いローテーションの、まだ済んでいない日のコマ
  def unsplit_slots(from)
    groups = RotationGroup.unscoped.where(site_id: id, site_shift_id: nil).select(:id)
    slots = ScheduleSlot.unscoped.where(rotation_group_id: groups, work_date: from..)
    open_dates = Current.set(site: self) { slots.distinct.pluck(:work_date).reject { |date| WorkDay.closed?(date) } }
    slots.where(work_date: open_dates)
  end

  def hours_both_or_none
    return if start_time.present? == end_time.present?

    errors.add(:base, "始業と終業は、両方とも入れてください（決めないなら両方とも空にします）")
  end
end
