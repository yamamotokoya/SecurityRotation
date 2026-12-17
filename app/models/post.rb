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
# 表示はドクロの印(最大3つ)で、配置場所の画面と配置の画面の配置場所のところだけに出す
# (時間割の画面・共有リンク〈スタッフ〉には出さない)。
# 2以上(HEAVY_BURDEN)を「負担度の高い配置場所」とし、責任者向けの「休憩が少なめの人」の一覧
# (RestHistory)で、直近の出勤で何コマ入ったかを数える。
# 今は知らせるだけで、時間割の自動生成(配置・休憩回し)には使わない(ROADMAP 2-13 の第1段階)。
#
# ■ 基本の配置場所(base_post。既定 false。ROADMAP 2-14)
# 毎日使う配置場所の印。その日の「必要」をまだ決めていない日は、基本の配置場所を
# 「必要」として扱う(書き込むのは、その日の必要の一覧を初めて読むとき。PostActivation の先頭)。
# 画面から新しく作るときは、チェックを入れた状態で出す(PostsController#new。2026-12-11。印の無い配置場所は
# 次の日に「不要」で始まり、使い始めた人が毎日スイッチを押し直していたため)。列の既定(false)と、
# 前からある配置場所の印は変えない。基本でない配置場所は、前の日の必要/不要を引き継がない(使う日だけの配置場所のため)
#
# ■ 必要な時間(need_start_minute・need_end_minute。2026-11-26。例外配置〈✎〉と例外専用の配置場所の代わり)
# その配置場所に人が要る時間(例: 11:00〜14:00 のお昼の窓口、16:30〜17:00 の閉館の見回り)。空なら一日中。
# 勤務日の0時からの分で持つ。終わりが始まり以前なら翌日の時刻(22:00〜02:00 は 22:00〜翌02:00)。
# 時間割は、この時間と重なるコマだけ、その配置場所に人を回す(少しでも重なれば要る。16:30〜16:45 なら 16:30〜17:00 のコマ)。
# 夜勤の班のコマ(翌02:00 は 26:00)とも、日をまたいだ同じ時刻として比べる(needed_between?)。
# だれが入るかは、登録の仕方で決まる(作り手の決め 2026-12-01。「同じ人が通しで入る」の決まりは作らない。交代で入ってよい):
# (A) ローテーションに組み込んだ配置場所(multi_post + rotation_group_code)は、そのローテーションの人が交代で受け持つ。
#     必要な時間の外は、その人たちはローテーションのほかの配置場所・休憩に回る(RotationScheduleGenerator の先頭)
# (B) どのローテーションにも組み込まない配置場所(交代ありの配置。open_on?)は、専用の人を取らず、その時間に休憩に
#     なっている人(その時刻に勤務時間内のローテーションの人)が入る(OpenPostFiller)。休憩回しが現場全体の日に、
#     休憩回しを共有するまとまりに入ったときは、休憩回しの人が入る(SharedReliefScheduler。同じ形)
#     ただし、その日に休憩中の人を出せる配置場所(ローテーションに組み込んだ配置場所・一日中の交代ありの配置。
#     Post.relief_source_on?)が1つも無い日は、一日中の交代ありの配置と同じに、その配置場所を1つの班として出勤した人で
#     交代して回す(自動配置で名札を付け、必要な時間の外は休憩。作り手の決め 2026-12-11「交代ありの配置なら交代するようにして」。
#     本番で、交代あり 10:00〜17:00 と交代なし 16:30〜17:00 だけの日に、交代ありの配置に1日中だれも入らず、
#     もう1人が時間割から消えていた)。交代なしの配置の人は、必要な時間の外はその交代に入る((C))。
#     線は「休憩中の人を出せる配置場所があるか」で引く(その日の配置場所の登録だけで決まるので、自動配置・休憩の見込み・
#     時間割が同じ答えになる。「休憩中の人が足りるか」は時間割を作ってみないと分からないため使わない。足りない時間は今までどおり
#     空けて知らせる)
#     ローテーションの中の配置場所は、2つに分ける(作り手の決め 2026-12-01 の3回目。spot?):
#     - 特定時間の配置: 必要な時間(ローテーションの勤務時間と重なる分)の長さが、そのローテーションの始業〜終業の
#       長さの50%以下のもの(ちょうど50%も特定時間)。例: ローテ 8:30〜17:00 の ビバリウム閉館 16:00〜16:30。
#       名札(専用の人)は付けない。自動配置はその分の人を、ローテーションの休憩回し(余った人・待機)に入れる
#       (StaffAllocator)。時間割では、そのコマに休んでいる人が入る(SharedReliefScheduler の「1つの班だけで回す」)
#     - 通常の配置: それ以外(一日中・50%より長い)。例: 同じローテの 弁天門入口 8:30〜16:00。名札を付け、ローテーション順に回る
#     ローテーションに入る人数は変えない(下の「同時に要る人数」「延べの人数」。特定時間の配置の分も数える)
# (C) 交代なしの配置(作り手の決め 2026-12-10。本番で、交代なし 16:30〜17:00 の人が 16:30 まで待機、交代ありの配置の人は休憩なしだった):
#     交代なしの配置はほとんどが短い時間なので、交代は要らない。必要な時間は専用の人が通しで入り、必要な時間の外は、
#     その時間に動いている交代ありの配置・ローテーションの交代と休憩回しに入る(待機にしない)。どの班へ入るかは、余った人と
#     同じ振り分け(RotationScheduleGenerator.distribute_relievers!)。入れる先の班が動いていない時間は、今までどおり待機。
#     休憩の時間を決めた交代なしの配置と、一日中(必要な時間が空)の交代なしの配置は今までどおり(専用の人が入り、外は待機)。
#     しくみは RotationScheduleGenerator の先頭の「交代なしの配置の必要な時間の外」。
#     必要な時間が1コマ以内の交代なしの配置は (D)。
# (D) 1コマ以内の配置場所(短い配置。short_on?。作り手の決め 2026-12-11 の2回目。本番で、交代あり 10:00〜16:30・
#     交代なし 16:00〜16:30・交代なし 16:30〜17:00 に2人で、2人とも名札が先の2つに付き、16:30〜17:00 の交代なしの配置に
#     だれも入らなかった。同時に要る人数〈peak_need〉はどの時刻も2人なのに):
#     どのローテーションにも組み込まない配置場所で、必要な時間の長さが1コマ以内なら、交代あり・交代なしに関係なく (B) と同じに
#     専用の人を取らず、その時間に休憩中・空いている人が入る(OpenPostFiller。自動配置で名札を付けない・休憩の見込みの班に数えない・
#     配置のカードで人数の不足にしない)。短い時間に専用の人を1人取ると、その人がほかの配置場所に回れず、人が足りなくなるため。
#     1コマは、この配置場所の交代の間隔(slot_minutes。この配置場所の RotationGroup の slot_duration_minutes。まだ無ければ
#     作るときと同じ30分。時間帯ごとのコマの決まりは見ない)。
#     休憩の人を出す配置場所(open_sources の rest: 1コマより長い交代ありの配置・一日中の交代ありの配置・ローテーション)が
#     その日に1つでもあれば、この形にする((B) の線〈relief〉より広い。ローテーションも一日中の交代ありの配置も無い日でも、
#     必要な時間のある長い交代ありの配置を、その配置場所の人で交代して回せば〈(B) の「ただし」〉、その休憩の人が入れるため)。
#     1つも無い日(短い配置と交代なしの配置だけの日)は、今までどおり (B)・(C) のとおり(交代なしは専用の人、交代ありはその人で交代)。
#     1コマより長い配置場所は今までどおり(救護室・お金や鍵を持つ所・資格の要る所は、交代なしの配置で専用の人を付けられる)。
#     休憩の時間を決めた交代なしの配置は、1コマ以内でも今までどおり(休憩の時間を決めたのは専用の人を付けるつもりのため)。
#     入れる人がいない時間は (B) と同じに空けて知らせる。
# 人数は時間で数える(自動配置〈StaffAllocator〉・ローテーションに入る人数〈RotationScheduleGenerator.build_cluster_data〉・
# 休憩の見込み〈RestForecast〉・「◯人足りない」〈DailyPlanBuilder.staff_shortage〉):
# - 同時に要る人数(peak_need): その時刻に要る配置場所の必要人数の合計の、いちばん多い時刻の人数
# - 延べの人数(average_need): 「必要人数 × 要る時間」の合計 ÷ 勤務時間。休憩の割合 (人数 − これ) ÷ 人数 に使う
# 一日中の配置場所だけなら、どちらも必要人数の合計(今までと同じ数・同じ結果)。
#
# ■ 休憩の時間(break_start_minute・break_end_minute。交代なしの配置だけ。2026-11-26。作り手の決め 案1)
# 交代なしの配置(お昼に閉める窓口など)の人の休憩(例: 12:00〜13:00)。空なら決めない(今までどおり休憩は入らない)。
# 時間割は、この時間をその人の休憩にし、配置場所は空く(交代の人は入らない)。必要な時間と組み合わせられる
# (必要な時間 9:00〜17:00・休憩の時間 12:00〜13:00)。持ち方・夜勤の比べ方は必要な時間と同じ。
# 休憩にするコマ(break_slot_minutes): 休憩の始まりが入っているコマから、休憩の長さの分だけ(足りなければ多めに1コマ)。
# 休憩が倍の長さにならず、0にもならないように。60分交代で 12:30〜13:30 なら 12:00 のコマだけ(13:00 は仕事)、
# 12:00〜13:00 なら 12:00 のコマだけ、20分の休憩なら始まりの入っている1コマ、90分の休憩なら2コマ。
# 例外配置(✎)で交代なしの配置の休憩を手動で入れていた代わり。交代なしの配置でなくなったら空に戻す。
#
# ■ 必要な勤務(post_site_shifts。勤務を分けた現場だけ。作り手の決め 2026-12-17)
# 早番だけ・遅番だけ要る配置場所の印。行の無い配置場所は全部の勤務で使う(今までと同じ)。必要な時間と一緒に決められる
# (その勤務の行があって、必要な時間が勤務と重なれば、その勤務で使う。within_shift)。
# 早番 06:00〜15:00・遅番 14:00〜23:00 のように重なる勤務では、必要な時間だけでは遅番だけにできないため、時刻とは別に持つ。
# - 全部の勤務を外しては保存できない(使わない日は、その日の「必要」のスイッチで決める。作り手の決め 6)
# - 全部の勤務を選んだら行を持たない(あとから勤務を足したときも、その勤務で使う)
# - ローテーションの勤務の欄で外した配置場所は、その勤務では要らない(RotationGroupsController#save_split_cycle。作り手の決め 1 の案A)。
#   どの勤務の欄でも選ばずにローテーションから外した配置場所は、行を消して全部の勤務に戻す(clear_shifts!)
# - 勤務を消すと、その勤務の行も消える(その勤務だけだった配置場所・残る勤務の全部を選んだことになった配置場所は、
#   行を持たず全部の勤務で使う)。分けるのをやめると全部消す
#
# ■ 例外専用の配置場所(exception_only)は 2026-11-26 に外した。列は残し、読むだけにする。
# 前に例外専用だった配置場所は、時間割に入れない古い配置場所として扱う: 基本の印と今日以降の「必要」は
# マイグレーション(20261126110000)で外した。不要な日にローテーションを作らない
# (RotationScheduleGenerator.protect_dormant_post_groups!)。その日の配置場所で「必要」にしたときだけ、
# ふつうの配置場所と同じに時間割に入る。
#
# ■ 休憩に入る休憩回し(列 relief_rotation_group_id)は 2026-11-26 に外した。休憩回しは現場ごとの範囲
# (Site#shared_relief)だけで決める。列は残すが、値は見ない(SharedReliefScheduler の先頭)
class Post < ApplicationRecord
  include SiteScoped
  include DemoLimited
  demo_limit 20, "配置場所", "か所"
  belongs_to :rotation_group, optional: true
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
  # 例外配置(✎)は 2026-11-26 に外した。前の記録を消すときのためだけに残す
  has_many :schedule_overrides, dependent: :destroy
  has_many :post_activations, dependent: :destroy
  # 必要な勤務(先頭の「必要な勤務」)
  has_many :post_site_shifts, dependent: :delete_all
  # ★ 追加: 必要な資格と有資格者の人数
  has_many :post_qualification_requirements, dependent: :destroy
  has_many :day_template_posts, dependent: :destroy
  accepts_nested_attributes_for :post_qualification_requirements, allow_destroy: true,
    reject_if: ->(attrs) { attrs["qualification_id"].blank? && attrs["id"].blank? }

  # 🆕 指定日に「本日必要」として有効化されているポストだけを対象にする。
  # スタッフの Staff.attending_on と同じ考え方で、配置場所の「登録」と
  # 「その日実際に必要かどうか」を分離するために使う。
  # まだ決めていない日は、先に基本の配置場所を「必要」にしてから読む(PostActivation.fill_base_posts_on!)
  scope :active_on, lambda { |date = Current.work_date|
    PostActivation.fill_base_posts_on!(date)
    activated_on(date)
  }

  # その日に「必要」と書いてある配置場所だけを読む(基本の配置場所を埋めない。書き込まない)。
  # 見るだけの画面(ログインなしの共有リンクの並べ替えなど)で使う。
  # 勤務が決まっていれば(Current.site_shift。SiteShift の先頭)、その勤務で使う配置場所だけ(within_shift)
  scope :activated_on, lambda { |date = Current.work_date|
    relation = where(id: PostActivation.where(active_date: date).select(:post_id))
    Current.site_shift ? relation.within_shift(Current.site_shift) : relation
  }

  # その勤務で使う配置場所: 必要な時間が空(一日中)の配置場所と、必要な時間が勤務の時間と重なる配置場所
  # (勤務日の0時からの分で比べ、日をまたいだ同じ時刻とも比べる。needed_between? と同じ)。
  # 一日中の配置場所は全部の勤務で使う。例: 受付 8:00〜20:00 は早番・遅番には出て、夜勤 22:00〜翌6:00 には出ない。
  # そのうえ、必要な勤務(先頭の「必要な勤務」)の行がある配置場所は、その勤務の行があるときだけ使う
  scope :within_shift, lambda { |shift|
    from, to = shift.window
    overlaps = [ -ShiftClock::DAY_MINUTES, 0, ShiftClock::DAY_MINUTES ].map do |offset|
      sanitize_sql_array([ "(posts.need_start_minute + ? < ? AND posts.need_end_minute + ? > ?)", offset, to, offset, from ])
    end
    chosen = sanitize_sql_array([ "EXISTS (SELECT 1 FROM post_site_shifts WHERE post_site_shifts.post_id = posts.id AND post_site_shifts.site_shift_id = ?)", shift.id ])
    where("posts.need_start_minute IS NULL OR posts.need_end_minute IS NULL OR #{overlaps.join(' OR ')}")
      .where("NOT EXISTS (SELECT 1 FROM post_site_shifts WHERE post_site_shifts.post_id = posts.id) OR #{chosen}")
  }

  # 基本の配置場所(前に例外専用だった配置場所は、印が残っていても入れない。先頭の「例外専用の配置場所」)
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

  # 必要な勤務の勤務ID(勤務の並び順)。行が無ければ、現場の全部の勤務
  # all_ids・chosen: 一覧でまとめて読んだもの(現場の勤務ID〈並び順〉・この配置場所の行の勤務ID)。無ければここで読む
  def shift_ids(all_ids: nil, chosen: nil)
    all_ids ||= SiteShift.unscoped.where(site_id:).order(:position, :id).ids
    chosen ||= PostSiteShift.unscoped.where(post_id: id).pluck(:site_shift_id)
    chosen.empty? ? all_ids : all_ids & chosen
  end

  # 必要な勤務の決まりを消す(全部の勤務で使う。ローテーションから外したとき。先頭の「必要な勤務」)
  def clear_shifts! = PostSiteShift.unscoped.where(post_id: id).delete_all

  # 必要な勤務を決める(先頭の「必要な勤務」)。ids: この現場の勤務ID。全部を外す・ほかの現場の勤務を含むときは
  # 書かずに false(errors に理由)。全部の勤務なら行を消す(全部の勤務で使う)
  def set_shifts!(ids)
    ids = Array(ids).compact_blank.map(&:to_i).uniq
    all_ids = SiteShift.unscoped.where(site_id:).ids
    if ids.empty?
      errors.add(:base, "「#{name}」の必要な勤務を1つ以上選んでください")
      return false
    end
    unless (ids - all_ids).empty?
      errors.add(:base, "「#{name}」の必要な勤務に、この現場に無い勤務が入っています")
      return false
    end

    transaction do
      rows = PostSiteShift.unscoped.where(post_id: id)
      if (all_ids - ids).empty?
        rows.delete_all
      else
        rows.where.not(site_shift_id: ids).delete_all
        (ids - rows.pluck(:site_shift_id)).each { |shift_id| PostSiteShift.create!(post: self, site_shift_id: shift_id) }
      end
    end
    true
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
  # 〈配置の画面など〉で「単独に変えたのにまだ循環グループとして表示される」
  # という不整合になっていた)
  before_validation { self.rotation_group_code = nil unless rotation_type == "multi_post" }

  # 必要な時間・休憩の時間(先頭)。画面からは「11:00」「14:00」の形で受け取る(空なら決めない)
  # (保存できなかったときは、入れた文字をそのまま出す)
  TIME_WINDOWS = {
    need: "必要な時間は、始まりと終わりを「11:00」の形で両方入れてください（一日中なら両方とも空にします）",
    break: "休憩の時間は、始まりと終わりを「12:00」の形で両方入れてください（決めないなら両方とも空にします）"
  }.freeze

  TIME_WINDOWS.each_key do |kind|
    define_method(:"#{kind}_start") do
      text = instance_variable_get(:"@#{kind}_start_text")
      text.nil? ? send(:"#{kind}_start_minute")&.then { |m| ShiftClock.label(m) } : text
    end
    define_method(:"#{kind}_end") do
      text = instance_variable_get(:"@#{kind}_end_text")
      text.nil? ? send(:"#{kind}_end_minute")&.then { |m| ShiftClock.label(m % ShiftClock::DAY_MINUTES) } : text
    end
    define_method(:"#{kind}_start=") { |text| instance_variable_set(:"@#{kind}_start_text", text.to_s.strip) }
    define_method(:"#{kind}_end=") { |text| instance_variable_set(:"@#{kind}_end_text", text.to_s.strip) }
  end

  before_validation { self.break_start_minute = self.break_end_minute = nil unless rotation_type == "fixed" }
  before_validation :apply_time_windows
  validate { @time_window_errors&.each { |message| errors.add(:base, message) } }

  # 一日中いる配置場所か(必要な時間を決めていない)
  def all_day? = need_start_minute.nil? || need_end_minute.nil?

  # 人が足りないコマで、先に埋める順(作り手の決め 2026-12-11 の3回目。SharedReliefScheduler の先頭の「人が足りないコマ」)。
  # 0 重要な配置場所 → 1 一日中の配置場所 → 2 必要な時間のある配置場所(足りなければ、ここから空ける)
  def staffing_rank = important? ? 0 : (all_day? ? 1 : 2)

  # 勤務の時間 ["09:00", "18:00"](この配置場所のローテーションの時間割を作る範囲〈RotationGroup#schedule_window〉。まだ無ければ現場の始業・終業。Site の先頭)。
  # 配置場所の登録・編集の一覧で、必要な時間が空のときに欄へ入れて見せる(そのまま保存すれば空のまま。PostsController#update)。
  # groups は名前で引ける RotationGroup(一覧でまとめて読んだもの。無ければここで探す)
  def working_hours(groups = nil)
    key = in_cycle? ? rotation_group_code : name
    group = groups ? groups[key] : RotationGroup.find_by(name: key)
    return [ Current.site.default_start_time, Current.site.default_end_time ].map { |time| time.strftime("%H:%M") } unless group&.start_time && group.end_time

    group.schedule_window.map { |minute| format("%02d:%02d", (minute / 60) % 24, minute % 60) }
  end

  # 「11:00〜14:00」「22:00〜翌02:00」。一日中なら nil
  def need_label = (all_day? ? nil : "#{ShiftClock.label(need_start_minute)}〜#{ShiftClock.label(need_end_minute)}")

  # from〜to(勤務日の0時からの分。夜勤の翌日の分は 24時間を足した分)のコマに、この配置場所の人が要るか。
  # 必要な時間と少しでも重なれば要る。日をまたいだ同じ時刻(1日ずらした時間)とも比べる
  def needed_between?(from, to)
    return true if all_day?

    [ -ShiftClock::DAY_MINUTES, 0, ShiftClock::DAY_MINUTES ].any? do |shift|
      from < need_end_minute + shift && to > need_start_minute + shift
    end
  end

  # その時刻(勤務日の0時からの分)に、この配置場所の人が要るか(必要な時間の中か。一日中なら いつも)
  def needed_at?(minute)
    return true if all_day?

    [ -ShiftClock::DAY_MINUTES, 0, ShiftClock::DAY_MINUTES ].any? { |shift| minute >= need_start_minute + shift && minute < need_end_minute + shift }
  end

  # from〜to のうち、この配置場所に人が要る分数(一日中なら to − from)
  def needed_minutes_within(from, to)
    return to - from if all_day?

    [ -ShiftClock::DAY_MINUTES, 0, ShiftClock::DAY_MINUTES ].sum do |shift|
      [ [ to, need_end_minute + shift ].min - [ from, need_start_minute + shift ].max, 0 ].max
    end
  end

  # ローテーションの中の、特定時間の配置か(先頭の「必要な時間」の「特定時間の配置と通常の配置」)。
  # その日に回るローテーションの始業〜終業(時間割を作る範囲。RotationGroup#schedule_window)のうち、
  # この配置場所に人が要る分数が、半分(50%)以下なら特定時間の配置。
  # 夜勤(日をまたぐ班)・22:00〜翌02:00 の必要な時間も、勤務日の0時からの分で比べる(needed_minutes_within)。
  # 一日中の配置場所・ローテーションに入っていない配置場所(その日だけ単独で使う日も)・ローテーションが見つからないとき・
  # 始業か終業が無いときは false。
  # group: その日のローテーション(呼び出し側がもう読んでいれば渡す。省略すればここで探す)
  def spot?(date = Current.work_date, group: nil)
    return false if all_day?

    code = cycle_code_on(date) or return false
    group ||= RotationGroup.multi_post.find_by(name: code)
    return false unless group&.start_time && group.end_time

    from, to = group.schedule_window(date)
    return false if to <= from

    needed_minutes_within(from, to) * 2 <= to - from
  end

  # どのローテーションにも組み込まない、必要な時間のある配置場所で、休憩中の人が入るものか(先頭の「必要な時間」の (B)・(D))。
  # 専用の人は取らず、その時間に休憩中の人が入る(OpenPostFiller)。
  # - 1コマ以内の配置場所(short_on?)は、交代あり・交代なしに関係なく、休憩の人を出す配置場所(Sources#rest)があれば true
  #   (作り手の決め 2026-12-11 の2回目)
  # - それより長い交代なしの配置は false(専用の人が入る)
  # - それより長い交代ありの配置は、休憩中の人を出せる配置場所(Sources#relief)があれば true。無ければ false(一日中の交代ありの
  #   配置と同じに、その配置場所の人で交代して回す。作り手の決め 2026-12-11)
  # sources: その日の配置場所から数えた Sources(配置場所をまとめて見る呼び出し側が1回だけ数えて渡す。
  # 省略すれば、その日の「必要」の配置場所を読んで数える)
  def open_on?(date = Current.work_date, sources: nil)
    return false if all_day? || cycle_code_on(date)

    sources ||= Post.open_sources(date)
    return sources.rest if short_on?(date)
    return false if rotation_type_on(date) == "fixed"

    sources.relief
  end

  # 必要な時間が1コマ以内か(先頭の「必要な時間」の (D))。1コマは、この配置場所の交代の間隔(slot_minutes)。
  # ローテーションに組み込んだ配置場所(特定時間の配置。spot?)・一日中の配置場所・休憩の時間を決めた交代なしの配置は false
  def short_on?(date = Current.work_date)
    return false if all_day? || cycle_code_on(date) || break_windows.any?

    need_end_minute - need_start_minute <= slot_minutes
  end

  # 1コマの長さ(分)。この配置場所の RotationGroup(交代ありの配置・交代なしの配置の専用のもの。名前が同じ)の交代の間隔。
  # まだ無ければ、作るときの既定と同じ30分(RotationGroup.for_post!)。時間帯ごとのコマの決まりは見ない
  def slot_minutes
    @slot_minutes ||= RotationGroup.where(name:).pick(:slot_duration_minutes) || RotationGroup::DEFAULT_SLOT_MINUTES
  end

  def reload(...)
    @slot_minutes = nil
    super
  end

  # 休憩中の人が入る配置場所を決めるための、その日の配置場所の数え(Post.open_sources)
  # relief: 休憩中の人を出せる配置場所があるか(ローテーションに組み込んだ配置場所・一日中の交代ありの配置)
  # rest: 休憩の人を出す配置場所があるか(1コマより長い交代ありの配置も含む。その配置場所を交代する人の休憩から入る)
  Sources = Struct.new(:relief, :rest)

  class << self
    # その日の Sources。posts: その日の「必要」の配置場所(省略すれば読む)
    def open_sources(date = Current.work_date, posts = nil)
      posts ||= active_on(date).includes(:post_activations).to_a
      Sources.new(relief_source_on?(date, posts),
                  posts.any? { |post| post.rotation_type_on(date) != "fixed" && !post.short_on?(date) })
    end

    # その日に、休憩中の人を出せる配置場所があるか(先頭の「必要な時間」の (B))。ローテーションに組み込んだ配置場所
    # (その日に単独で使うものは除く)と、一日中の交代ありの配置。交代なしの配置・必要な時間のある交代ありの配置だけの日は false。
    # posts: その日の「必要」の配置場所(省略すれば読む)
    def relief_source_on?(date = Current.work_date, posts = nil)
      posts ||= active_on(date).includes(:post_activations)
      posts.any? { |post| post.rotation_type_on(date) != "fixed" && (post.all_day? || post.cycle_code_on(date)) }
    end

    # 同時に要る人数(先頭の「必要な時間」)。from〜to(勤務日の0時からの分。nil なら時刻を問わない)の中で、
    # 要る人数の合計がいちばん多い時刻の人数。一日中の配置場所だけなら必要人数の合計と同じ
    def peak_need(posts, from = nil, to = nil)
      posts = posts.to_a
      return 0 if posts.empty?

      points = posts.reject(&:all_day?).flat_map do |post|
        [ -ShiftClock::DAY_MINUTES, 0, ShiftClock::DAY_MINUTES ].map { |shift| post.need_start_minute + shift }
      end
      points = points.select { |minute| from.nil? || (minute >= from && minute < to) }
      points << from if from
      points = [ nil ] if points.empty?
      points.map do |minute|
        posts.sum { |post| minute.nil? || post.needed_at?(minute) ? post.required_count.to_i : 0 }
      end.max
    end

    # 延べで数えた、平均して同時に要る人数(from〜to の間の「必要人数 × 要る分数」の合計 ÷ 長さ)。
    # 休憩の割合 (人数 − これ) ÷ 人数 に使う。一日中の配置場所だけなら必要人数の合計と同じ
    def average_need(posts, from, to)
      return posts.sum { |post| post.required_count.to_i }.to_f if to <= from

      posts.sum { |post| post.required_count.to_i * post.needed_minutes_within(from, to) }.to_f / (to - from)
    end
  end

  # 「12:00〜13:00」。休憩の時間を決めていなければ nil
  def break_label = (break_start_minute && break_end_minute ? "#{ShiftClock.label(break_start_minute)}〜#{ShiftClock.label(break_end_minute)}" : nil)

  # 休憩の時間(日をまたいだ同じ時刻も。夜勤のコマ 翌02:00 = 26:00 と比べるため)。決めていなければ空
  def break_windows
    return [] unless rotation_type == "fixed" && break_label

    [ -ShiftClock::DAY_MINUTES, 0, ShiftClock::DAY_MINUTES ].map { |shift| [ break_start_minute + shift, break_end_minute + shift ] }
  end

  # from〜to の行が休憩の時間と重なるか(時間割の表で「空き」ではなく「（休憩の時間）」と出すため)
  def break_overlaps?(from, to) = break_windows.any? { |start, finish| from < finish && to > start }

  # 交代なしの配置の人を休憩にするコマの始まり(勤務日の0時からの分の集まり。先頭の「休憩の時間」)。
  # slots: 班のコマ [[始まり, 終わり], ...](分。時間の順)
  def break_slot_minutes(slots)
    break_windows.each_with_object(Set.new) do |(start, finish), minutes|
      first = slots.index { |from, to| from <= start && start < to } || slots.index { |from, _| from >= start && from < finish }
      next unless first

      covered = 0
      slots.drop(first).each do |from, to|
        break if covered >= finish - start

        minutes << from
        covered += to - from
      end
    end
  end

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

  # 画面から受け取った「11:00」「14:00」を、勤務日の0時からの分にする(終わりが始まり以前なら翌日の時刻)
  def apply_time_windows
    @time_window_errors = []
    TIME_WINDOWS.each do |kind, message|
      start_text, end_text = instance_variable_get(:"@#{kind}_start_text"), instance_variable_get(:"@#{kind}_end_text")
      next if start_text.nil? && end_text.nil?
      next if kind == :break && rotation_type != "fixed" # 休憩の時間は交代なしの配置だけ

      if start_text.to_s.empty? && end_text.to_s.empty?
        send(:"#{kind}_start_minute=", nil)
        send(:"#{kind}_end_minute=", nil)
        next
      end

      start_minute, end_minute = ShiftClock.minutes(start_text.to_s), ShiftClock.minutes(end_text.to_s)
      if start_minute.nil? || end_minute.nil? || start_minute >= ShiftClock::DAY_MINUTES || end_minute >= ShiftClock::DAY_MINUTES
        @time_window_errors << message
        next
      end
      end_minute += ShiftClock::DAY_MINUTES if end_minute <= start_minute
      send(:"#{kind}_start_minute=", start_minute)
      send(:"#{kind}_end_minute=", end_minute)
    end
  end

  def preserve_unrecorded_slots
    ScheduleRecorder.preserve!(schedule_slots) unless destroyed_by_association&.active_record.in?([ Site, Organization ])
  end
end
