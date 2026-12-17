class RotationGroup < ApplicationRecord
  include SiteScoped
  include DemoLimited
  demo_limit 30, "ローテーション", "つ"

  # ■ 勤務の写し(site_shift_id。勤務を分けた現場だけ。SiteShift の先頭)
  # 勤務を分けた現場では、ローテーションを勤務ごとの写しにする(利用者には選ばせない。for_post! が作る)。
  # 写しは元と同じ名前で、site_shift_id で見分ける。時刻は勤務の時刻(schedule_window も広げない)、
  # 順番(rotation_sequence)・交代の間隔は元・ほかの写しとそろえる(sync_copies)。時間帯ごとのコマの決まりは写しごと。
  # 今の勤務(Current.site_shift)で絞る:
  # - 勤務が決まっていれば、その勤務の写しだけ
  # - 分けていない現場(勤務が1つ以下)は、勤務の無いローテーションだけ(今までと同じ。勤務の無い現場には写しが無い)
  # - 分けた現場で勤務が決まっていなければ絞らない(元と、全部の勤務の写し)
  # 勤務をまたいで見るときは across_shifts
  belongs_to :site_shift, optional: true
  # 写しの時刻は、いつも勤務の時刻(ローテーションの画面で時刻を入れて保存しても、勤務の時刻に戻す。勤務の時刻は勤務の画面で変える)。
  # 本番で(2026-12-18 の時間割): 早番 09:30〜15:00・遅番 15:00〜20:00 の現場で、早番のタブを開いたままローテーションを作ったら、
  # 早番の写しにフォームの時刻(現場の始業・終業 09:30〜20:00)が入り、早番の人の時間割が 20:00 まで作られた
  before_validation :follow_shift_hours, if: :site_shift_id?
  default_scope do
    if Current.site_shift then where(site_shift_id: Current.site_shift.id)
    else where("rotation_groups.site_shift_id IS NULL OR rotation_groups.site_id IN (#{SPLIT_SITE_IDS})")
    end
  end
  SPLIT_SITE_IDS = "SELECT site_shifts.site_id FROM site_shifts GROUP BY site_shifts.site_id HAVING COUNT(*) >= 2".freeze

  # 今の現場の、全部の勤務のローテーション(勤務の絞り込みを通さない。夜勤が続いているか・済んだ日かを見るとき)
  def self.across_shifts
    if Current.site then unscoped.where(site_id: Current.site.id)
    elsif Current.tenant_required then none
    else unscoped
    end
  end

  # 記録(ScheduleRecord)に残す名前。勤務の写しは「早番・東まわり」
  def record_name
    return name unless site_shift_id

    @record_shift_name ||= SiteShift.unscoped.where(id: site_shift_id).pick(:name)
    @record_shift_name ? "#{@record_shift_name}・#{name}" : name
  end

  attribute :start_time, WallClockTime.new
  attribute :end_time, WallClockTime.new
  enum :rotation_type, { single_post: 0, multi_post: 1, fixed: 2 }

  # ■ 班の回り方(rotation_style)。いつも rotate(複数の配置場所を回る。班の全員が巡回順どおりに
  # 班の配置場所を回り、余っている人が順番に休む)。
  # 「配置場所は固定」(stay)は 2026-11-21 に画面から外し、マイグレーションで今あるデータも rotate に変えた。
  # 2026-11-26 に計算(SharedReliefScheduler・RestForecast・StaffAllocator)からも外した。列と enum の値は残すが、見ない。
  # 「rotate」は Relation の rotate(配列の並べ替え)とぶつかるので、絞り込み(scope)は作らない
  enum :rotation_style, { rotate: 0, stay: 1 }, validate: true, scopes: false

  # ■ 基本のローテーション(base_rotation。既定 false。ROADMAP 2-14 の1)
  # 毎日使うローテーションの印。その日の「必要」をまだ決めていない日は、このローテーションに入っている
  # 配置場所すべて(基本の配置場所〈Post#base_post〉でなくても)を「必要」にする(PostActivation の先頭)。
  # 配置場所を回るローテーション(multi_post)だけに付ける。交代ありの配置の専用のもの(single_post)は、
  # 配置場所の base_post で足りるので付けない(付いていても外す)
  before_validation { self.base_rotation = false unless multi_post? }
  scope :base_rotations, -> { multi_post.where(base_rotation: true) }

  def rotation_type_text
    case rotation_type
    when "single_post" then "単独配置"
    when "multi_post"  then "ローテーションで回す"
    when "fixed"       then "交代なしの配置"
    else rotation_type
    end
  end

  has_many :rotation_group_posts, dependent: :destroy
  has_many :posts, through: :rotation_group_posts

  has_many :rotation_group_staffs, dependent: :destroy
  has_many :staffs, through: :rotation_group_staffs

  # 消す前に、まだ記録になっていない日のコマを記録へ先に残す(ScheduleRecordDay の先頭)
  before_destroy :preserve_unrecorded_slots, prepend: true
  has_many :schedule_slots, dependent: :destroy

  has_many :rotation_group_time_rules, dependent: :destroy
  accepts_nested_attributes_for :rotation_group_time_rules, allow_destroy: true, reject_if: :all_blank

  # 例外配置は 2026-11-26 に外した。前の記録を一緒に消すためだけに残す(ScheduleOverride の先頭)
  has_many :schedule_overrides, dependent: :destroy

  validates :name, presence: true
  # 交代の間隔は5分以上(24時間の当務でも1日のコマが多くなりすぎないように)
  MIN_SLOT_MINUTES = 5
  # 新しく作るときの交代の間隔(for_post!。配置場所の「1コマ」の長さにも使う。Post#slot_minutes)
  DEFAULT_SLOT_MINUTES = 30
  validates :slot_duration_minutes, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: MIN_SLOT_MINUTES }

  # 循環グループの画面で選んだ配置場所(保存前に入れる)。
  # 選んだ数と、交代ありの配置場所かどうかを確かめるのに使う
  attr_accessor :chosen_posts

  # グループは名前で探して使い回す(for_post!)ので、同じ現場のほかのグループや
  # 配置場所と名前が重なると、別のものが混ざってしまう
  # (勤務の写しは元と同じ名前なので、同じ勤務の中でだけ比べる)
  validate :cycle_name_not_taken, if: :multi_post?
  # 順番・交代の間隔・名前を変えたら、元・ほかの勤務の写しにもそろえる(先頭の「勤務の写し」)
  after_update :sync_copies
  validate :enough_chosen_posts, if: -> { multi_post? && chosen_posts }

  MIN_CYCLE_POSTS = 2

  # ★ 追加: 時間割(コマ)・メンバーは日付ごとに持つ(work_date)。
  # 担当ポスト(posts)・時間設定・巡回順序は「パターンの定義」として日付を
  # またいで共有する。
  def slots_on(date)
    schedule_slots.where(work_date: date)
  end

  def staffs_on(date)
    staffs.where(rotation_group_staffs: { work_date: date })
  end

  # 指定日のメンバーを staff_ids の顔ぶれに揃える(他の日付のメンバーには触れない)
  def set_staffs_on!(date, staff_ids)
    staff_ids = staff_ids.map(&:to_i).uniq
    transaction do
      memberships = rotation_group_staffs.where(work_date: date)
      memberships.where.not(staff_id: staff_ids).delete_all
      (staff_ids - memberships.pluck(:staff_id)).each do |staff_id|
        rotation_group_staffs.create!(staff_id: staff_id, work_date: date)
      end
    end
  end

  # arrival_minute: 来る時刻(RotationGroupStaff の先頭)。nil なら最初のコマから
  def add_staff_on!(date, staff, arrival_minute: nil)
    rotation_group_staffs.find_or_create_by!(staff: staff, work_date: date).tap do |membership|
      membership.update!(arrival_minute:) if membership.arrival_minute != arrival_minute
    end
  end

  # ■ 夜勤(日をまたぐ班。決まりは ShiftClock の先頭)
  # 終業が始業以前(同じ時刻を含む)なら、翌日の終業とみなす(最長24時間)。
  # 22:00〜06:00 は 22:00〜翌06:00、9:00〜9:00 は 9:00〜翌9:00 の24時間の当務。
  # 夜勤の日付は始まった日。コマ・メンバー・出勤は、始まった日の分として持つ
  def crosses_midnight?
    return false if start_time.nil? || end_time.nil?

    end_time.strftime("%H:%M") <= start_time.strftime("%H:%M")
  end

  # 始業と終業が同じ時刻(24時間の当務)
  def full_day? = crosses_midnight? && end_time.strftime("%H:%M") == start_time.strftime("%H:%M")

  # この班の時刻を、勤務日の0時からの分にする。日をまたぐ班では、始業より前の時刻は翌日
  # (コマの終わり ending: true は、始業と同じ時刻も翌日。24時間の当務の最後のコマの終わり)
  def day_minute(time, ending: false)
    minute = ShiftClock.minutes(time)
    return minute unless crosses_midnight?

    start = ShiftClock.minutes(start_time)
    (ending ? minute <= start : minute < start) ? minute + ShiftClock::DAY_MINUTES : minute
  end

  # ■ 時間割を作る範囲(schedule_window。作り手の決め 2026-12-11 案2・案D)
  # 出勤した人は、ほかの班が受け持たない時間なら、現場の始業〜終業(Site の先頭)まで時間割に残す。配置場所に入っていない
  # 時間は休憩・待機(配置場所の必要な時間の外。Post の先頭)。
  # 本番で: 前の日から使っている現場で、配置Aの班の終業が 16:30 のまま(現場は 10:00〜17:00)になっていて、時間割が
  # 16:30 で切れ、16:30〜17:00 の配置Cにだれも入らなかった。
  # - 班の時刻が現場より短ければ、その外側(始業の前・終業の後)を現場の始業・終業まで広げる。ただし、その側に
  #   勤務の区切りになるほかの班が1つでもあれば、その側は広げない(案D。早番 9:00〜13:00・遅番 13:00〜18:00 のように、
  #   班を勤務の区切りに使う現場があるため。早番・遅番のあいだに隙間〈13:00〜14:00〉があっても、どちらにも付けない。
  #   隙間はその現場の決めた区切りとして扱い、配置場所が空けば時間割の画面で知らせる)
  # - 勤務の区切りになる班は、その日に「必要」の配置場所を回すローテーションと、一日中の交代ありの配置の班
  #   (shift_group_windows)。交代なしの配置・必要な時間のある配置場所の班は、人の勤務の区切りではない(その時間だけ人が要る
  #   配置場所)ので数えない(数えると、配置C 16:30〜17:00 の班があるだけで配置Aの班を広げなくなる)
  # - 班の時刻が現場より長ければ、長い分も残す(現場の時間より早く来る・遅くまでいる勤務を消さない)
  # - 現場の時間と重ならない班(昼の現場の夜勤など)は、別の勤務なので班の時刻のまま
  # - 現場の始業・終業を決めていない現場(この決まりの前に作った現場)は、今までどおり班の時刻
  # 班の時刻は、そのほかは今までどおり使う(交代の間隔・時間帯ごとのコマの決まり〈広げた時間にもその時刻どおり効く〉・
  # 夜勤かどうか・時刻の書き方)。
  # [始まり, 終わり](勤務日の0時からの分)。班の時刻も現場の時刻も無ければ nil
  # 勤務の写し(先頭)は、勤務の始業〜終業のまま(勤務が1日の勤務の区切りなので広げない)
  def schedule_window(date = Current.work_date)
    own = [ day_minute(start_time), day_minute(end_time, ending: true) ] if start_time && end_time
    return own if site_shift_id && own
    place = site || Current.site
    return own unless place&.hours_set?

    from = ShiftClock.minutes(place.start_time)
    to = ShiftClock.minutes(place.end_time)
    to += ShiftClock::DAY_MINUTES if to <= from
    return [ from, to ] unless own
    return own unless own[0] < to && from < own[1]

    others = place.id == Current.site&.id ? RotationGroup.shift_group_windows(date).except(name).values : []
    before = from < own[0] && others.none? { |a, b| a < own[0] && b > from }
    after = own[1] < to && others.none? { |a, b| a < to && b > own[1] }
    [ before ? from : own[0], after ? to : own[1] ]
  end

  # 勤務の区切りになる班(schedule_window の先頭)のその日の時刻 { 班の名前 => [始まり, 終わり] }。
  # 今の現場(Current.site)の分だけ数える(リクエストの外で現場が決まっていなければ空。そのときは区切りを見ずに広げる)
  def self.shift_group_windows(date = Current.work_date)
    return {} unless Current.site

    names = Post.active_on(date).includes(:post_activations).to_a.filter_map do |post|
      post.cycle_code_on(date) || (post.name if post.all_day? && post.rotation_type_on(date) != "fixed")
    end
    where(name: names.uniq).select { |group| group.start_time && group.end_time }
                           .to_h { |group| [ group.name, [ group.day_minute(group.start_time), group.day_minute(group.end_time, ending: true) ] ] }
  end

  # 写しの時刻を勤務の時刻にそろえる(先頭の「勤務の写し」。保存はしない)
  def follow_shift_hours
    shift = site_shift
    return unless shift

    self.start_time = shift.start_time
    self.end_time = shift.end_time
  end

  # この班の時刻を「22:00」「翌02:00」の形で
  def clock_label(time, ending: false) = ShiftClock.label(day_minute(time, ending:))

  # 同じ勤務日の中で、ほかの班と勤務時間が重なるか。昼の班(8:00〜17:00)と夜勤の班
  # (22:00〜翌6:00)のように重ならない班どうしは、そもそも休憩回しの人を分け合えない
  def hours_overlap?(other)
    return false if [ start_time, end_time, other.start_time, other.end_time ].any?(&:nil?)

    day_minute(start_time) < other.day_minute(other.end_time, ending: true) &&
      other.day_minute(other.start_time) < day_minute(end_time, ending: true)
  end

  # いま動いている夜勤 [前の日, 夜勤の終わりの日時]。なければ nil。
  # 今の現場の日をまたぐ班のうち、前の日にコマかメンバーがある班(前の日に実際に夜勤が動いた班)の
  # 終わり(班の終業と、翌日のコマの終わりの遅いほう)がまだ来ていなければ、前の日を返す。
  # 日をまたぐ班があっても、前の日に動いていなければ今日のまま(当務と日勤がある現場で、
  # 当務の無かった日の翌朝に日勤の出勤を付けると前の日に入る、ということが無いように)
  # 勤務を分けた現場では、全部の勤務で見る(今の勤務が早番でも、前の日の夜勤が続いていれば前の日)
  def self.running_night_shift(now = Time.current)
    yesterday = now.to_date - 1
    groups = across_shifts.select(&:crosses_midnight?)
    return nil if groups.empty?

    slots = ScheduleSlot.unscoped.where(work_date: yesterday, rotation_group_id: groups.map(&:id)).to_a
    members = RotationGroupStaff.unscoped.where(work_date: yesterday, rotation_group_id: groups.map(&:id)).distinct.pluck(:rotation_group_id)
    ends = groups.select { |group| members.include?(group.id) || slots.any? { |slot| slot.rotation_group_id == group.id } }
                 .map { |group| ShiftClock.at(yesterday, group.day_minute(group.end_time, ending: true)) }
    return nil if ends.empty?

    ends_at = (ends + slots.map { |slot| slot.real_range.end }).max
    [ yesterday, ends_at ] if now < ends_at
  end

  # 勤務時間の書き方。「08:00〜17:00」「22:00〜翌06:00」「09:00〜翌09:00（24時間）」
  def hours_label
    return "" if start_time.nil? || end_time.nil?

    text = "#{clock_label(start_time)}〜#{clock_label(end_time, ending: true)}"
    full_day? ? "#{text}（24時間）" : text
  end

  # 1日全体の時間の書き方(勤務を分けた現場の一覧・時間割の見出し)。
  # 勤務の写しの時刻は勤務の時刻(先頭の「勤務の写し」)なので、早番のタブで「09:30〜15:00」とだけ出すと
  # 「20時まで要るのに15時まで？」と迷う(作り手の声 2026-12-17)。同じ現場・同じ名前の写しを勤務の並び順に集めて、
  # 1日の始まり〜終わりと、勤務ごとの時刻を出す。写しの無い勤務は出さない。
  # 「09:30〜20:00（早番 09:30〜15:00・遅番 15:00〜20:00）」。写しが1つなら「09:30〜15:00（早番）」。
  # 分けていない現場(写しが無い)は hours_label のまま
  def day_hours_label
    breakdown = day_hours_breakdown
    breakdown ? "#{day_hours_range}（#{breakdown}）" : hours_label
  end

  # 1日の始まり〜終わり「09:30〜20:00」(分けていない現場は hours_label)
  def day_hours_range
    shifts = shifts_with_copies
    return hours_label if shifts.empty?

    "#{ShiftClock.label(shifts.map { |shift| shift.window.first }.min)}〜#{ShiftClock.label(shifts.map { |shift| shift.window.last }.max)}"
  end

  # 勤務ごとの時刻「早番 09:30〜15:00・遅番 15:00〜20:00」。写しが1つなら勤務の名前だけ。分けていない現場は nil
  def day_hours_breakdown
    shifts = shifts_with_copies
    return nil if shifts.empty?
    return shifts.first.name if shifts.one?

    shifts.map { |shift| "#{shift.name} #{shift.hours_label}" }.join("・")
  end

  # この名前の写しがある勤務(勤務の並び順。同じ現場の中だけ)
  def shifts_with_copies
    return @shifts_with_copies if defined?(@shifts_with_copies)
    return [] if site_id.nil? || name.blank?

    shift_ids = RotationGroup.unscoped.where(site_id:, name: name_in_database || name).where.not(site_shift_id: nil).pluck(:site_shift_id)
    return [] if shift_ids.empty?

    @shifts_with_copies = SiteShift.unscoped.where(site_id:, id: shift_ids).order(:position, :id).to_a
  end

  # この循環グループに入っている配置場所(このグループ名を持つもの)。
  # 時間割を作った日かどうかに関係なく、グループの中身を見せる画面で使う。
  # 交代ありの配置・固定配置の専用グループでは、リンクしている配置場所をそのまま返す
  def candidate_posts
    return posts unless multi_post?

    Post.where(rotation_type: "multi_post", rotation_group_code: name)
  end

  class << self
    # あるポストが現在選択している(rotation_type / rotation_group_code)
    # RotationGroupを返す。無ければ既定値で新規作成する。既存のレコードを
    # 再利用する場合も、rotation_typeは必ず最新の値に同期させる(同名の
    # グループが以前は別の種別だった場合に古い値が残り、一覧の種別
    # フィルタから漏れて表示されなくなる不具合があったため)。
    #
    # ★ 重要: 「本日必要かどうか」(PostActivation)とは無関係に呼び出せる。
    # グループの所属設定はポストの日々の必要/不要とは別の関心事であり、
    # 本日たまたま不要なポストの所属グループまで消してしまうと、配置場所
    # 一覧(候補グループ表示)とローテーショングループ一覧の表示が食い違う
    # 原因になる。
    # solo: 循環グループに入っている配置場所を、その日は交代ありの配置として使うとき
    # 勤務が決まっていれば(Current.site_shift)、その勤務の写しを探して、無ければ作る(先頭の「勤務の写し」)。
    # 写しの時刻は勤務の時刻。順番・交代の間隔などは、同じ名前の元(無ければほかの勤務の写し)から写す
    def for_post!(post, solo: false)
      type = solo ? "single_post" : (post.rotation_type.presence || "single_post")
      name = name_for(post, solo:)

      # 勤務が決まっていなければ元(勤務の無いローテーション)を使う(分けていない現場では、もともと全部が元)
      group = (Current.site_shift ? all : where(site_shift_id: nil)).find_or_create_by!(name: name) do |g|
        g.rotation_type = type
        # 時刻は現場の始業・終業から始める(Site の先頭。決めていない現場は 8:00〜17:00)
        g.start_time = Current.site&.default_start_time || Time.zone.parse(Site::DEFAULT_START)
        g.end_time = Current.site&.default_end_time || Time.zone.parse(Site::DEFAULT_END)
        g.slot_duration_minutes = DEFAULT_SLOT_MINUTES
        copy_from_source!(g, name) if Current.site_shift
      end
      group.update!(rotation_type: type) unless group.rotation_type == type
      # 前に勤務と違う時刻で保存された写し(先頭の follow_shift_hours の本番の例)は、ここで勤務の時刻に直す
      group.save! if group.site_shift_id && group.tap(&:follow_shift_hours).changed?
      group.post_ids |= [ post.id ] unless group.post_ids.include?(post.id)
      group
    end

    # 配置場所が入るローテーションの名前(for_post!。循環グループならその名前、ほかは配置場所の名前)
    def name_for(post, solo: false)
      type = solo ? "single_post" : (post.rotation_type.presence || "single_post")
      code = post.rotation_group_code.presence
      (type == "multi_post" && code.present?) ? code : post.name
    end

    private

    # 勤務の写しを作るときの中身(for_post!)
    COPIED_COLUMNS = %w[slot_duration_minutes rotation_sequence rotation_style base_rotation].freeze
    def copy_from_source!(group, name)
      shift = Current.site_shift
      group.site_shift = shift
      group.start_time = shift.start_time
      group.end_time = shift.end_time
      source = unscoped.where(site_id: shift.site_id, name:).where("rotation_groups.site_shift_id IS NULL OR rotation_groups.site_shift_id <> ?", shift.id)
                       .order(Arel.sql("rotation_groups.site_shift_id IS NOT NULL"), :id).first
      group.assign_attributes(source.attributes.slice(*COPIED_COLUMNS)) if source
    end
  end

  # ★ 追加: 循環の並び順（「ポストA→ポストB→休憩→ポストC」のように、
  # 休憩を好きな位置に挟んだ巡回順を指定したい場合に使う）。
  # rotation_sequence列にJSON配列で
  #   [{"type":"post","post_id":1},{"type":"rest"},{"type":"post","post_id":2}]
  # のように保存する。
  def sequence_items
    return [] if rotation_sequence.blank?

    JSON.parse(rotation_sequence)
  rescue JSON::ParserError
    []
  end

  def sequence_items=(items)
    self.rotation_sequence = items.to_json
  end

  # 保存済みの並び順と、現在の担当ポストを突き合わせて正規化したものを返す
  # (rotation_sequence自体は更新しない)。
  # ・既に脱退した(担当ポストから外れた)ポストの項目は取り除く
  # ・並び順にまだ登場していない担当ポストは末尾に追加する
  # ・並び順が未設定(空)の場合は、担当ポストの登録順がそのまま使われる
  #   ＝ 従来通り「登録順×必要人数」で自動的に並ぶ動作と完全に一致する
  #
  # ★ 引数省略時のデフォルトはcandidate_posts(候補登録ベース)を使う。
  # 巡回順序編集画面はパターンの定義を確認・編集する画面であり、本日
  # アクティブかどうかに関係なく正しい構成を見せる必要があるため
  # (実際の時間割生成時はRotationScheduleGenerator側で本日アクティブな
  # postsを明示的に渡しているので、ここは影響しない)。
  def normalized_sequence_items(current_posts = candidate_posts.to_a)
    current_post_ids = current_posts.map(&:id)

    items = sequence_items.select do |item|
      item["type"] == "rest" || current_post_ids.include?(item["post_id"])
    end

    seen_post_ids = items.filter_map { |item| item["post_id"] if item["type"] == "post" }
    missing_posts = current_posts.reject { |post| seen_post_ids.include?(post.id) }
    missing_posts.each { |post| items << { "type" => "post", "post_id" => post.id } }

    items
  end

  private

  def preserve_unrecorded_slots
    ScheduleRecorder.preserve!(schedule_slots) unless destroyed_by_association&.active_record.in?([ Site, Organization ])
  end

  # 同じ名前の元・ほかの勤務の写し(先頭の「勤務の写し」。勤務の無い現場では、名前が重ならないので空)
  def copies
    others = RotationGroup.unscoped.where(site_id:, name: name_before_last_save || name).where.not(id:)
    site_shift_id ? others : others.where.not(site_shift_id: nil)
  end

  SYNCED_COLUMNS = %w[name slot_duration_minutes rotation_sequence rotation_style base_rotation].freeze
  def sync_copies
    changed = saved_changes.slice(*SYNCED_COLUMNS).transform_values(&:last)
    return if changed.empty?

    copies.update_all(changed.merge("updated_at" => Time.current))
  end

  def cycle_name_not_taken
    return if name.blank?

    if RotationGroup.unscoped.where(site_id: site_id || Current.site&.id, site_shift_id:, name:).where.not(id:).exists? || Post.where(name:).exists?
      errors.add(:name, "「#{name}」は、ほかのローテーションか配置場所で使われています。別の名前にしてください")
    end
  end

  def enough_chosen_posts
    if chosen_posts.size < MIN_CYCLE_POSTS
      errors.add(:base, "ローテーションには、配置場所を#{MIN_CYCLE_POSTS}カ所以上選んでください")
    end
    if chosen_posts.any? { |post| post.rotation_type == "fixed" }
      errors.add(:base, "交代なしの配置はローテーションに入れられません")
    end
    taken = chosen_posts.select { |post| post.in_cycle? && post.rotation_group_code != name_in_database }
    if taken.any?
      errors.add(:base, "「#{taken.map(&:name).join('」「')}」はほかのローテーションに入っています")
    end
  end
end
