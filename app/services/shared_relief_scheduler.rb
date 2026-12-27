# 休憩回しをローテーションをまたいで共有して、その日の時間割を作る。
#
# これまでは班ごとに人数を振り分け、班の中だけで交代していたので、休憩の割合が
# 班の人数で決まってしまい、「1人で回す交代ありの配置の班は交代なし」「3カ所を5人で
# 回す班は40%休憩」のように偏っていた。ここでは、各班に必要人数ぶんの「持ち場の人」
# を置き、余った人を「休憩回し」として班をまたいで動かす。
#
# ■ 休憩回しの範囲(現場の設定 Site#shared_relief。ROADMAP 2-16)
# - 入(標準): 現場全体で休憩をそろえる。余った人は休憩回しになり、コマの長さ(交代間隔)が同じで
#   コマの区切りがそろうローテーションと交代ありの配置の休憩に入る。交代ありの配置には専属の休憩回しを付けない
#   (交代ありの配置の人は持ち場の人で、どこかの休憩回しが休憩に入る)
# - 切: ローテーションごと・配置場所ごとに付ける。余った人をローテーションごと(交代ありの配置ごと)に配り、その中で順番に休む
#   (RotationScheduleGenerator)
# 選ぶのは、この範囲(全体で回す/ローテーションごと)だけ(配置の画面の切り替え。ReliefSettingsController)。配置場所ごとに「どのローテーションの休憩回しが
# 入るか」を選ぶ仕組み(Post#relief_rotation_group)は、わかりにくいので 2026-11-26 に外した(列は残すが値は見ない)。
# 入のとき、コマの長さが違うローテーションどうしは休憩回しを共有しない(作り手の決め)。共有できるものどうしで
# 「まとまり」を作り(shared_bundles。2つ以上そろうものだけ)、まとまりごとに休憩回しを回す。
# ■ 共有できる(shareable?。作り手の決め 2026-11-21)
# - 勤務時間が重なり、重なっている間のコマの区切りがどちらも同じ(=コマの長さが同じで、区切りの時刻がそろう)。
#   始業・終業はずれていてよい(交代ありの配置の時間は、作ったときの既定 8:00〜17:00 のままのことが多いため)
# - 30分コマで 8:00 始まりと 8:15 始まりのように、区切りがずれるものは共有しない
# - 夜勤は勤務日の0時からの分(翌2:00 は 26:00)で比べる(ShiftClock の先頭)
# ■ 始業・終業がずれるまとまりの時間割
# コマの並びは、まとまりの全部の班のコマを合わせたもの。それぞれのコマでは、その時間に動いている班の席だけを埋める。
# 持ち場の人は自分の班の勤務時間だけ時間割に入る。休憩回しの人は、2つ以上の班が動いている時間(重なっている間)だけ
# 入る。たとえば ローテーション 8:30〜17:00 と交代ありの配置 8:00〜17:00 なら、8:00〜8:30 は交代ありの配置の人だけが
# 働き(始業直後で休憩は要らない時間)、8:30〜17:00 は休憩回しが両方の休憩に入る。
# 配置の画面の休憩の見込み(RestForecast)は、まとまり全体の「(人数 − 延べの人数) ÷ 人数」で出す
# (延べの人数は Post の先頭の「必要な時間」。重なっていない時間の分だけ、実際の時間割とは少しずれる)。
# 余った人をどのまとまりに何人付けるかは、まとまり(と、どこともそろわないローテーション・交代ありの配置)ごとの
# 「人数 ÷ 必要人数」がいちばん小さい所へ1人ずつ足して決める(RotationScheduleGenerator.distribute_relievers!)。
# 休憩の割合は (人数 − 必要人数) ÷ 人数 なので、こうすると休憩の割合がまとまりどうしでもなるべくそろう
# (休憩はコマの数で数えるが、コマの長さが違っても、割合がそろえば1日の休憩の時間もそろう)。
# どことも刻みがそろわない交代ありの配置は、共有する相手がいないので、今までどおりその配置場所の中で回す
# (余った人が付けば、その人と交代で休む)。
#
# コマごとに
#   1. これまでの休憩がいちばん少ない人から休ませる(全員の休憩がコマ1つ分の差以内にそろう)
#   2. 持ち場の人は自分の班の巡回順序どおりに回る
#   3. 空いた席に、働いている休憩回しの人を入れる
# 資格が要る席に資格者が足りなければ、同じコマの資格者と入れ替える(satisfy_qualifications!)。ただし資格者の休憩は
# 取り上げない(資格者が1人でも休憩は回し、その休憩のあいだは資格の無い人が入る。時間割の画面で知らせる。
# 決まりは RotationScheduleGenerator の先頭と同じ)。
# 時間割のマスの変更(ScheduleOverride の先頭。休憩・必要な時間の配置場所)は先に入れる。変えた人の持ち場の席は
# このコマは空けたままにする(ほかの人で埋めない。休ませる人がその分減る)。変えた人は資格者の入れ替えでも動かさない。
# 配置場所の必要な時間(Post の先頭の「必要な時間」)の外のコマでは、その配置場所の席は作らない(休ませる人がその分増える。
# 持ち場の人の席が無いコマは、その人も休憩回しと同じに扱い、空いた席に入るか休む)。
# どのローテーションにも組み込まない必要な時間のある配置場所(Post#open_on?)がまとまりに入ったときは、専用の持ち場の人を
# 付けず(自動配置でも取らない)、その時間に空いている人が入る(OpenPostFiller と同じ形)。
#
# ■ 1つの班だけで回す(record: false。2026-12-01)
# 休憩回しが「ローテーションごと」の日でも、必要な時間のある配置場所を組み込んだローテーションは、その班だけのまとまりで
# ここを使って回す(RotationScheduleGenerator の先頭)。そのときは:
# - 共有の記録(WorkDay#shared_relief)を書かない(作り直しは RotationScheduleGenerator から。「休憩回しを共有中」とも出さない)
# - ローテーション順を守る(作り手の決め 2026-12-01。休憩の少ない人から休ませると、4人で2か所のとき
#   「入口 → 休 → 出口 → 休」と仕事1コマ・休憩1コマの交互になっていたため。schedule_cycle_slot_time)。
#   配置場所は2つに分けて扱う(分け方は Post#spot? の1か所で決める。Post の先頭の「必要な時間」):
#   - 通常の配置(順番で回る配置場所。一日中か、必要な時間がローテーションの始業〜終業の50%より長いもの。入口〈9:00〜16:00〉・出口など)
#   - 特定時間の配置(時間だけの配置場所。必要な時間が50%以下のもの。ちょうど50%も。小獣館開館・観覧通路入口・アイアイ など)。
#     名札(専用の人)は付かない(StaffAllocator)
#   1. 前のコマで順番の k 番目の配置場所にいた人は、次のコマは、順番で次の(そのコマで必要な)順番で回る配置場所へ進む。
#      順番の最後の配置場所を終えた人(次に必要な配置場所が無い人)は休憩に入る(時間だけの配置場所へは続けて進めない)
#   2. ローテーション順に「休憩」(＋休憩を挟む)があれば、その位置で休憩に入り、次のコマは印の次へ進む
#   3. 空いた順番で回る配置場所(とくに順番の最初の配置場所)には、休んでいる人のうち休憩が長く続いている人
#      (同じなら1日の休憩が多い人)を入れる。足した人・遅く来た人は、来たコマで先に入る。
#      これで1日の休憩の差が1コマより開いたら、「1日の休憩が多い人(同じなら休憩が長く続いている人)から入れる」形でも
#      1日分を作り、差の小さいほうを使う(run_day。同じなら前者)
#   4. 時間だけの配置場所には、そのコマで休んでいる人のうち1日の休憩がいちばん多い人を入れる(余分な仕事なので、休憩の多い人に
#      回して偏りを減らす。作り手の決め 2026-12-01 の2回目。順番の続きで送り込むと、時間だけの配置場所が順番の途中にあるとき、
#      その前を回った人だけ「出口 → 観覧通路入口 → アイアイ」と休まずに続き、4人の1日の休憩が 150〜270分とずれたため)。
#      休んでいる人で足りなければ、順番の最後を終えたばかりの人(順番の続き)、それでも足りなければ「休憩」の印で休んでいる人。
#      入った人は、次のコマは休んでいる人の中へ戻る
#   5. 必要な時間の外の配置場所は順番から飛ばす(16:00 以降の入口など)
#   6. 資格者・D の人の入れ替え・NGペア・マスの変更・二重にしないことは、ほかの回し方と同じ
#   7. 1コマ目は、一日中の配置場所だけのローテーション(RotationScheduleGenerator)と同じ並びから始める(start_places。
#      順番で回る配置場所と「休憩」の印だけで並べる)。時間だけの配置場所が1つも要らない時間は、一日中の配置場所だけの
#      ローテーションと同じ回り方になる(4人で2か所なら「入口 → 出口 → 休 → 休」)
#
# ■ 人が足りないコマ(作り手の決め 2026-12-11 の3回目「人が足りない日は、一日中の配置場所と重要な配置場所を先に埋め、
# 短い配置場所から空ける」。fill_by_rank!)
# 開発の現場で、2人で入口・出口(一日中)・休憩所前(12:00〜13:00)を持つローテーションの日に、ローテーション順で回すと
# 入口 12:30〜13:00 が空き、短い休憩所前に人が入っていた(どれを空けるかの基準が無かった)。
# どの回し方でも、席を埋めたあとに空いた席が残れば(必要な人数に足りないコマ)、先に埋める順(Post#staffing_rank)で並べ直す:
#   1. 重要な配置場所 2. 一日中の配置場所 3. 必要な時間のある配置場所(ここから空ける)
# 空いた席より順の遅い席に人がいれば、その人を空いた席へ移す(同じ順の中は今の順のまま)。人が足りているコマは何も変えない。
# マスの変更で入った人は動かさない。NGペアの相手がいる配置場所へは移さない。資格者・D の人の入れ替えはこのあと。
# 最後まで空いた席を「入れる人がいません」と知らせる。一日中の配置場所だけのローテーション(RotationScheduleGenerator)も同じ。
#
# 共有するのは、固定配置でなく、上の「共有できる」班どうしだけ(shared_bundles で束ねる)。
# 巡回順序に「休憩」の印がある班も共有する。共有する日は休憩の位置を自動で決めるので、
# 巡回順序の休憩の印は使わず、持ち場を回る順番だけを使う(1つの班だけで回すときは、印の位置で休む)。
#
# 「配置場所は固定」の回り方(rotation_style の stay)は 2026-11-21 に画面から外し、データも rotate に変えたので、
# 2026-11-26 に計算からも外した(持ち場の人も、いつも巡回順序どおりに回る)。
#
# ■ 当日の朝に足した人は、来た時刻から後だけ組み直す(from_minute。RotationScheduleGenerator の先頭。ROADMAP 2-14 の3)
# まとまりのどの班に人を足しても、まとまりの全部の班を、来た時刻から後だけ作り直す。前のコマはそのまま残す。
# - 足した人は、どの班の持ち場の人にもならず、休憩回しの人になる(班のメンバーで、記録の持ち場にも休憩回しにも
#   いない人は休憩回し。下の prepare_people)
# - 前のコマを、これまでの休憩・続けて働いた数・前の席として読み込んでから続きを作る(replay_kept)。
#   持ち場の人の巡回順序も、コマの番号で続きから回る
# - 足した人(前のコマの無い人)のこれまでの休憩は、前からいる人のいちばん少ない数とみなす(来てすぐ休憩に
#   入らないように。休憩の少ない人から休ませるので、ほかの人と並んでから順番が来る)。来たコマでは、ほかの人を先に休ませる
#   (休む人数がほかの人より多いときだけ、来たコマで休む)
# - 遅く来た人は、どの作り直しでも来た時刻(RotationGroupStaff#arrival_minute)より前のコマに入れない。
#   同じ人がその日いくつかの班のメンバーになるので、来た時刻は作り直す前に人ごとに読み、メンバーを書き直したあとに書き戻す
class SharedReliefScheduler
  # 席(position はローテーション順の中の位置。「休憩」の印も数える)
  Seat = Struct.new(:group, :post, :index, :position, keyword_init: true)
  # ローテーション順の「休憩」の印(1つの班だけで回すときに使う)
  Mark = Struct.new(:position, keyword_init: true)

  # groups: 共有する RotationGroup
  # regulars: { group_id => [スタッフ, ...] } 各班の持ち場の人(評価が高い順)
  # relievers: 休憩回しの人
  # 班のメンバー(staffs_on)に、どちらにも入っていない人がいれば(あとから班に加えた人など)、
  # 休憩回しの人として扱う
  # from_minute: 来た時刻(勤務日の0時からの分)。これより前に始まるコマは残し、後ろだけ作り直す。nil なら1日分
  # arrivals: その日の来た時刻({ スタッフID => 分 })。省略したらメンバーの行から読む(RotationGroupStaff.arrivals_on)
  # record: false なら、共有の記録(WorkDay#shared_relief)を書かない。必要な時間のある配置場所を組み込んだローテーションを、
  # その班だけで回すとき(RotationScheduleGenerator の先頭)。休憩回しを共有したことにはしない(「共有中」とも出さない)
  def initialize(groups, regulars:, relievers:, date: Current.work_date, from_minute: nil, arrivals: nil, record: true)
    @record = record
    @groups = groups.sort_by(&:id)
    @date = date
    @from_minute = from_minute
    @arrivals = arrivals || RotationGroupStaff.arrivals_on(date, group_ids: @groups.map(&:id))
    @given_regulars = regulars.transform_keys(&:to_i)
    @relievers = relievers.uniq
    @warnings = []
  end

  attr_reader :warnings

  class << self
    # 時間割を作る班のうち、休憩回しを共有するまとまり([[班, ...], ...])。固定配置でない班を、
    # 共有できるものどうしで束ねる(2つ以上そろうものだけ。大きいまとまりから)。
    # 現場の設定で「ローテーションごと・配置場所ごとに付ける」にしているときは共有しない(空)
    def shared_bundles(groups, date)
      return [] unless enabled?(groups)

      bundle_shareable(groups.reject(&:fixed?).uniq, date)
        .select { |bundle| bundle.size >= 2 }.sort_by { |bundle| [ -bundle.size, bundle.map(&:id).compact.min.to_i ] }
    end

    # 班を、共有できる(shareable?)ものどうしのまとまりに分ける(1班だけのまとまりも返す。コマが作れない班は入れない)。
    # 新しい班は、共有できる班のいるまとまりへ入る。いくつものまとまりと共有できれば、それらを1つにまとめる
    # (8:00〜12:00 と 13:00〜17:00 の班も、8:00〜17:00 の班を通して1つになる)。
    # ただし、まとまりの中で勤務時間が重なる班どうしは、どれも共有できる(区切りのそろわない班どうしは入れない)
    def bundle_shareable(groups, date)
      slots = groups.to_h { |group| [ group, minute_slots(group, date) ] }.reject { |_, list| list.empty? }
      fits = ->(a, b) { !hours_cross?(slots[a], slots[b]) || shareable?(slots[a], slots[b]) }
      bundles = []
      slots.each_key do |group|
        joined = [ group ]
        bundles.select { |bundle| bundle.any? { |other| shareable?(slots[group], slots[other]) } }.each do |bundle|
          next unless bundle.all? { |other| joined.all? { |member| fits.(member, other) } }

          joined.concat(bundle)
          bundles.delete(bundle)
        end
        bundles << joined
      end
      bundles
    end

    # 班のコマを、勤務日の0時からの分で([[開始, 終了], ...]。夜勤の翌日の分は 24時間を足した分)
    def minute_slots(group, date) = RotationScheduleGenerator.new(group, date:).time_slots.map { |a, b| [ ShiftClock.slot_minute(a), ShiftClock.slot_minute(b) ] }

    # 2つの班のコマ(minute_slots)で、勤務時間が重なるか
    def hours_cross?(a, b) = [ a.first.first, b.first.first ].max < [ a.last.last, b.last.last ].min

    # 休憩回しを共有できるか: 勤務時間が重なり、重なっている間のコマの区切りがどちらも同じ(先頭の「共有できる」)
    def shareable?(a, b)
      return false if a.empty? || b.empty? || !hours_cross?(a, b)

      from = [ a.first.first, b.first.first ].max
      to = [ a.last.last, b.last.last ].min
      inside = ->(list) { list.select { |start, finish| start >= from && finish <= to } }
      shared = inside.(a)
      shared.any? && shared == inside.(b) && shared.first.first == from && shared.last.last == to
    end

    # 休憩回しを共有する班(まとまりを問わず)
    def shared_groups(groups, date) = shared_bundles(groups, date).flatten

    # 現場の設定(Site#shared_relief)。入(標準)なら現場全体で休憩をそろえる。切ならローテーションの中だけで回す
    def enabled?(groups) = (groups.filter_map(&:site).first || Current.site)&.shared_relief? || false

    # その日の共有の記録(WorkDay#shared_relief)。勤務を分けた現場でも日の行に持つ(WorkDay の先頭。
    # 勤務ごとのまとまりの記録が並ぶ。まとまりは勤務をまたがない)
    def saved(site_id, date) = WorkDay.unscoped.find_by(site_id:, date:, site_shift_id: nil)&.shared_relief.presence || {}

    def save!(site_id, date, value)
      WorkDay.unscoped.find_or_create_by!(site_id:, date:, site_shift_id: nil).update!(shared_relief: value)
    end

    def shared_on?(group, date) = shared_record_for(group, date).present?

    # 休憩回しを共有したまとまりごとの記録("shared" => [{ group_ids・regulars・reliever_ids }, ...])。
    # まとまりが1つだけだった頃の記録(group_ids などを直接持つ)も、1つのまとまりとして読む
    LEGACY_KEYS = %w[group_ids regulars reliever_ids].freeze
    def shared_records(site_id, date)
      value = saved(site_id, date)
      records = Array(value["shared"])
      records = [ value.slice(*LEGACY_KEYS) ] if records.empty? && value["group_ids"].present?
      records
    end

    def shared_record_for(group, date) = shared_records(group.site_id, date).find { |record| Array(record["group_ids"]).include?(group.id) }

    # 休憩回しを共有した日の、休憩回しの人(全部のまとまり)。共有しない日は空。
    # group_ids を渡すと、その班が入っているまとまりの人だけ(勤務を分けた現場で、今見ている勤務の分だけ)。
    # 記録は日の行に勤務をまたいで並ぶので、絞らないと、遅番の「全体で回す」の記録の休憩回しの人が、
    # 「ローテーションごと」で作り直した早番の時間割にも「全体の休憩回し」として出ていた
    # (本番で 2026-12-23: 早番と遅番の両方に出る人。早番だけ作り直した日)
    def shared_reliever_ids(site_id, date, group_ids: nil)
      records = shared_records(site_id, date)
      if group_ids
        wanted = Array(group_ids).map(&:to_i)
        records = records.select { |record| (Array(record["group_ids"]).map(&:to_i) & wanted).any? }
      end
      records.flat_map { |record| Array(record["reliever_ids"]).map(&:to_i) }.to_set
    end

    # 班ごとの、全体の休憩回しの人({ 班のID => スタッフIDの Set })。共有リンクで、勤務ごとの表に分けて出すときに使う
    def shared_reliever_ids_by_group(site_id, date)
      shared_records(site_id, date).each_with_object(Hash.new { |h, k| h[k] = Set.new }) do |record, map|
        ids = Array(record["reliever_ids"]).map(&:to_i)
        Array(record["group_ids"]).each { |gid| map[gid.to_i].merge(ids) }
      end
    end

    # 「複数の配置場所を回る」班・交代ありの配置の共有の記録を書く(同じ班が入っている古い記録は置き換える)。
    # ほかのキー(以前の「配置場所は固定」の記録 "stay" など)は残す
    def save_shared!(site_id, date, record)
      drop_shared!(site_id, date, record["group_ids"])
      value = saved(site_id, date)
      save!(site_id, date, value.merge("shared" => shared_records(site_id, date) + [ record ]))
    end

    # group_ids の班が入っているまとまりの記録を消す。まとまりの班がもう1つも無い記録(配置場所をローテーションにまとめて、
    # 交代ありの配置の班が消えたときなど)も消す(本番で 2026-12-18: 勤務を分けた現場で、消えた班の記録が日の行に残り、
    # 早番の人が「全体の休憩回し」に出ていた。勤務ごとに作り直すときは、その勤務の今ある班の記録しか消さないため)
    def drop_shared!(site_id, date, group_ids)
      records = shared_records(site_id, date)
      alive = RotationGroup.unscoped.where(id: records.flat_map { |record| Array(record["group_ids"]) }).pluck(:id).to_set
      records = records.reject do |record|
        ids = Array(record["group_ids"]).map(&:to_i)
        (ids & Array(group_ids).map(&:to_i)).any? || ids.none? { |id| alive.include?(id) }
      end
      value = saved(site_id, date).except(*LEGACY_KEYS, "shared")
      save!(site_id, date, records.any? ? value.merge("shared" => records) : value)
    end

    # その日の時間割のうち、交代間隔や時間がほかの班とそろわず、休憩回しを共有できていない班。
    # 固定配置でない班が2つ以上あるときだけ返す(1班だけなら共有する相手がいない)
    def unshared_groups(groups, date)
      return [] unless enabled?(groups)

      candidates = groups.reject(&:fixed?)
      return [] if candidates.size < 2

      shared_ids = shared_records(candidates.first.site_id, date).flat_map { |record| Array(record["group_ids"]) }
      slots = candidates.to_h { |group| [ group, minute_slots(group, date) ] }
      # 出すのは、勤務時間が重なるのに、コマの長さが違う・区切りがずれるため共有できない班だけ。
      # 勤務時間がほかのどの班とも重ならない班(昼の班がある日の夜勤の班など)は、時間をそろえる話ではないので出さない
      candidates.select do |group|
        next false if shared_ids.include?(group.id) || slots[group].empty?

        candidates.any? { |other| other != group && slots[other].any? && hours_cross?(slots[group], slots[other]) && !shareable?(slots[group], slots[other]) }
      end
    end

    # 共有した班のどれか1つを作り直すときは、共有したまとまりごと作り直す(休憩回しが
    # 班をまたぐので、1つだけ作り直すと二重配置になる)。コマの刻みを変えるなどして
    # まとまりが分かれた・共有から外れたときは、休憩回しの人を「人数 ÷ 必要人数」の小さい所へ
    # 振り分け直す(一括で作るときと同じ考え方。先頭の「休憩回しの範囲」)。共有から外れた班は班の中だけで回す
    # (現場の設定を「ローテーションごと・配置場所ごとに付ける」に変えた日は、その日の共有の記録があっても全部の班が外れる)
    def regenerate!(group, date, from_minute: nil)
      record = shared_record_for(group, date)
      return false unless record

      arrivals = RotationGroupStaff.arrivals_on(date, group_ids: record["group_ids"])
      groups = RotationGroup.where(id: record["group_ids"]).to_a
      regulars = Array(record["regulars"]).to_h { |gid, ids| [ gid.to_i, Staff.where(id: ids).index_by(&:id).values_at(*ids).compact ] }
      relievers = Staff.where(id: record["reliever_ids"]).to_a

      bundles = shared_bundles(groups, date)
      if bundles.size == 1 && bundles.first.size == groups.size
        return new(bundles.first, regulars: regulars.slice(*groups.map(&:id)), relievers:, date:, from_minute:, arrivals:).call
      end

      # 人数は時間で数える(延べの人数。Post の先頭の「必要な時間」。一日中の配置場所だけなら必要人数の合計)
      required = lambda do |gs|
        gs.sum do |g|
          posts = g.posts_on(date).to_a
          next posts.sum { |p| p.required_count.presence || 1 } unless g.start_time && g.end_time

          Post.average_need(posts, *g.schedule_window(date))
        end
      end
      dropped = groups - bundles.flatten
      # 記録の後に班へ足した人(当日の朝に足した人など。記録の持ち場にも休憩回しにもいない班のメンバー)は、
      # 足した班に残す。共有から外れた班はメンバーを書き直すので、ここで拾っておかないと時間割から落ちる
      known_ids = (regulars.values.flatten + relievers).map(&:id).to_set
      added = groups.to_h { |g| [ g.id, g.staffs_on(date).reject { |staff| known_ids.include?(staff.id) } ] }
      units = dropped.map { |g| { groups: [ g ], staffs: regulars.fetch(g.id, []) + added[g.id], relievers: [], required: required.([ g ]) } }
      units += bundles.map { |gs| { groups: gs, staffs: gs.flat_map { |g| regulars.fetch(g.id, []) }, relievers: [], required: required.(gs), bundle: true } }
      relievers.each do |staff|
        unit = units.min_by { |u| (u[:staffs].size + u[:relievers].size).to_f / [ u[:required], 1 ].max }
        unit[:relievers] << staff
      end

      # 作り直しに失敗したら(コマが作れない・例外)、記録も時間割も元に戻す
      results = {}
      ScheduleSlot.transaction(requires_new: true) do
        drop_shared!(group.site_id, date, record["group_ids"])
        units.each do |unit|
          if unit[:bundle]
            success = new(unit[:groups], regulars: regulars.slice(*unit[:groups].map(&:id)), relievers: unit[:relievers], date:, from_minute:, arrivals:).call
            unit[:groups].each { |g| results[g.id] = success }
          else
            g = unit[:groups].first
            g.set_staffs_on!(date, (unit[:staffs] + unit[:relievers]).map(&:id))
            RotationGroupStaff.restore_arrivals!(date, arrivals, group_ids: record["group_ids"])
            results[g.id] = RotationScheduleGenerator.new(g, date:, from_minute:, arrivals:, follow: false).call
          end
        end
        raise ActiveRecord::Rollback unless results.fetch(group.id, false)
      end
      results.fetch(group.id, false)
    end
  end

  def call
    prepare_time_slots
    return false if @time_slots.empty?

    prepare_people
    return false if @people.empty?

    ScheduleSlot.transaction do
      # 来た時刻から後だけ組み直すときは、前のコマを残す(先頭の「来た時刻から後だけ組み直す」)
      slots = ScheduleSlot.where(rotation_group_id: @groups.map(&:id), work_date: @date).to_a
      @kept_slots = @from_minute ? slots.select { |slot| slot.start_minute < @from_minute } : []
      # 前のコマが1つも無ければ(まだ時間割が無い)、1日分を作る
      @from_minute = nil if @kept_slots.empty?
      ScheduleSlot.where(id: (slots - @kept_slots).map(&:id)).destroy_all
      kept_by_minute = @kept_slots.group_by(&:start_minute)
      run_day(kept_by_minute)
      # 1つの班だけで回すとき、1日の休憩の差が1コマより開いたら、空いた配置場所へ「1日の休憩が多い人」から入れる形でも作り、
      # 差の小さいほうを使う(先頭の「1つの班だけで回す」の3)
      if !@record && rest_spread > 1
        first = day_result
        run_day(kept_by_minute, pick: :total)
        restore_day(first) if rest_spread >= first[:spread]
      end
      write_memberships
      RotationGroupStaff.restore_arrivals!(@date, @arrivals, group_ids: @groups.map(&:id))
      record = { "group_ids" => @groups.map(&:id),
                 "regulars" => @regulars.to_h { |group, staffs| [ group.id.to_s, staffs.map(&:id) ] },
                 "reliever_ids" => @floaters.map(&:id) }
      self.class.save_shared!(@groups.first.site_id, @date, record) if @record
    end
    true
  end

  private

  # 1日分のコマを順に作る(残す前のコマは読み込むだけ)。
  # pick: 1つの班だけで回すときに、空いた配置場所へ休んでいる人のだれを先に入れるか
  # (:streak 休憩が長く続いている人から / :total 1日の休憩が多い人から)
  def run_day(kept_by_minute, pick: :streak)
    @pick = pick
    reset_day
    @time_slots.each_with_index do |(start_time, end_time), t|
      minute = ShiftClock.slot_minute(start_time)
      if @from_minute && minute < @from_minute
        replay_kept(kept_by_minute.fetch(minute, []))
      else
        schedule_slot_time(t, start_time, end_time)
      end
    end
  end

  # 1日の休憩(コマの数)の、いちばん多い人と少ない人の差(時間割に入った人の中で)
  def rest_spread
    counts = @people.select { |staff| @seen.include?(staff.id) }.map { |staff| @rests[staff.id] }
    counts.empty? ? 0 : counts.max - counts.min
  end

  def day_result = { spread: rest_spread, rests: @rests, slots_written: @slots_written, warnings: @warnings }

  def restore_day(result)
    @rests = result[:rests]
    @slots_written = result[:slots_written]
    @warnings = result[:warnings]
  end

  # 1日分を作り直すたびに、数えたものを空にする
  def reset_day
    @seen = Set.new
    @warnings = []
    @rests = Hash.new(0)
    @streak = Hash.new(0)
    @rest_streak = Hash.new(0) # 続けて休んでいるコマの数
    @position = {} # 1つの班だけで回すときの、ローテーション順の中の位置(席か「休憩」の印。休んでいる人の中なら無し)
    @cycle_started = false
    @previous_seat = {}
    @slots_written = Hash.new { |h, k| h[k] = [] }
  end

  # まとまりの全部の班のコマを合わせて並べる(先頭の「始業・終業がずれるまとまりの時間割」)。
  # @active_groups[コマの番号] = そのコマに動いている班
  def prepare_time_slots
    by_group = @groups.to_h { |group| [ group, RotationScheduleGenerator.new(group, date: @date).time_slots ] }
    @time_slots = by_group.values.flatten(1).uniq { |a, b| [ ShiftClock.slot_minute(a), ShiftClock.slot_minute(b) ] }.sort_by { |a, _| ShiftClock.slot_minute(a) }
    @active_groups = @time_slots.map do |slot|
      key = slot.map { |time| ShiftClock.slot_minute(time) }
      @groups.select { |group| by_group[group].any? { |pair| pair.map { |time| ShiftClock.slot_minute(time) } == key } }
    end
    # 特定時間の配置(先頭の「1つの班だけで回す」。Post#spot?。ローテーションの始業〜終業の50%以下しか要らない配置場所)
    @spot_post_ids = @groups.to_h { |group| [ group, group.posts_on(@date).select { |post| post.spot?(@date, group:) }.map(&:id).to_set ] }
  end

  # 通常の配置(順番で回る配置場所)の席か(そうでなければ、特定時間の配置の席)
  def main_seat?(seat) = !@spot_post_ids.fetch(seat.group, Set.new).include?(seat.post.id)

  # そのコマに時間割に入る人。持ち場の人は自分の班が動いている時間だけ、休憩回しの人は2つ以上の班が動いている時間だけ
  # (1班だけのまとまりでは、その班の時間ずっと)
  # 遅く来た人は、来た時刻より前には入れない(先頭の「来た時刻から後だけ組み直す」)
  def present_at(t)
    active = @active_groups[t]
    floaters_in = active.size >= [ 2, @groups.size ].min
    minute, to = @time_slots[t].map { |time| ShiftClock.slot_minute(time) }
    @people.select do |staff|
      next false if @arrivals.fetch(staff.id, minute) > minute
      # 交代なしの配置で必要な時間に入っている人は、そのコマは入れない(RotationScheduleGenerator の先頭の「交代なしの配置の必要な時間の外」)
      next false if @away.fetch(staff.id, []).any? { |start, finish| start < to && finish > minute }

      (group = @home_group[staff.id]) ? active.include?(group) : floaters_in
    end
  end

  def prepare_people
    @seats_by_group = @groups.to_h { |group| [ group, seats_for(group) ] }
    @regulars = {}
    extras = []
    @groups.each do |group|
      given = @given_regulars.fetch(group.id, [])
      seats = @seats_by_group[group]
      # 1つの班だけで回すとき(record: false)は、班の全員が持ち場の人(巡回順序どおりに回り、余っている人が順番に休む)
      keep = @record ? seats.size : given.size
      @regulars[group] = given.first(keep)
      extras.concat(given.drop(keep))
    end
    # 班のメンバーなのにどちらにも入っていない人(あとから班に加えた人など)も休憩回しにする。
    # ただし、共有していない班にその日入っている人(共有から外れた班へ配り直した人など)は除く
    known_ids = (@regulars.values.flatten + @relievers + extras).map(&:id)
    # (どこにも組み込まない必要な時間の配置場所の班〈OpenPostFiller〉は、休憩中に入っただけなので「ほかの班」に数えない)
    open_ids = OpenPostFiller.targets(@date).values.map(&:id)
    elsewhere_ids = RotationGroupStaff.where(work_date: @date).where.not(rotation_group_id: @groups.map(&:id) + open_ids).pluck(:staff_id)
    extras.concat(@groups.flat_map { |group| group.staffs_on(@date).to_a }.uniq.reject { |staff| known_ids.include?(staff.id) || elsewhere_ids.include?(staff.id) })
    @floaters = (@relievers + extras).uniq
    @people = (@regulars.values.flatten + @floaters).uniq
    @away = RotationScheduleGenerator.fixed_duty_windows(@people.map(&:id), @date, except_group_ids: @groups.map(&:id))
    reset_day

    @requirements = QualificationBook.requirements_by_post(@seats_by_group.values.flatten.map { |seat| seat.post.id }.uniq)
    @qualification_book = QualificationBook.new(@people)
    @ng_pairs = NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set
    @changes = ScheduleOverride.by_staff_minute(@date, @people.map(&:id))
    order_regulars_by_assignment!
    swap_caution_relievers!
    @home_group = @regulars.flat_map { |group, staffs| staffs.map { |staff| [ staff.id, group ] } }.to_h
  end

  # 休憩回しに評価 D(要注意人物)の人がいて、まとまりに重要な配置場所を含むローテーション(guarded?)があれば、
  # D の人を、重要な配置場所の無いローテーション・交代ありの配置の持ち場の人(D でない人)と入れ替える。
  # 休憩回しの人は、持ち場の人が休むコマにまとまりのどの席へも入るので、そのままだと D の人が重要な配置場所に入る
  # (StaffAllocator の「重要な配置場所に D の人を入れない」を、休憩回しでも守る)。
  # 入れ替えた人は休憩回しになる。資格者が減る入れ替え・NGペアの相手がいるローテーションへの入れ替えはしない。
  # 入れ替える相手がいなければそのまま(配置の画面で知らせる。RotationsHelper の重要な配置場所の知らせ)
  def swap_caution_relievers!
    open_groups = @groups.reject { |group| @seats_by_group[group].any? { |seat| guarded?(seat) } }
    return if open_groups.size == @groups.size || open_groups.empty?

    @floaters.select(&:caution?).each do |staff|
      open_groups.each do |group|
        regulars = @regulars[group]
        requirements = @seats_by_group[group].flat_map { |seat| requirement_for(seat.post) }
        i = regulars.index do |regular|
          !regular.caution? && requirements.all? { |req| qualified?(staff, req) || !qualified?(regular, req) } &&
            (regulars - [ regular ]).none? { |other| @ng_pairs.include?([ staff.id, other.id ]) }
        end
        next unless i

        @floaters[@floaters.index(staff)] = regulars[i]
        regulars[i] = staff
        break
      end
    end
  end

  # 班の巡回順序から、休憩を除いた席(必要人数ぶん)を並べる。
  # 「休憩」の印も入れた並び(@items_by_group)も残す(1つの班だけで回すときに、その位置で休むため)
  # 配置場所は、その日(今の勤務)に必要なものだけ(RotationGroup#posts_on)
  def seats_for(group)
    posts = group.posts_on(@date).to_a
    by_id = posts.index_by(&:id)
    items = []
    group.normalized_sequence_items(posts).each do |item|
      if item["type"] == "rest"
        items << Mark.new(position: items.size)
      elsif (post = by_id[item["post_id"]])
        (post.required_count.presence || 1).times { items << Seat.new(group:, post:, position: items.size) }
      end
    end
    (@items_by_group ||= {})[group] = items
    items.grep(Seat).each_with_index.map { |seat, index| seat.tap { seat.index = index } }
  end

  def schedule_slot_time(t, start_time, end_time)
    return schedule_cycle_slot_time(t, start_time, end_time) unless @record

    time_key = ShiftClock.slot_minute(start_time)
    filled = {} # seat => staff

    # 1. このコマに動いている班の席のうち、必要な時間に入る配置場所の席だけを埋める
    to = ShiftClock.slot_minute(end_time)
    @active_seats = @active_groups[t].flat_map { |group| @seats_by_group[group] }.select { |seat| seat.post.needed_between?(time_key, to) }
    present = present_at(t)
    seed_arrivals(present)

    # 時間割のマスの変更(ScheduleOverride の先頭)を先に入れる。変えた人の持ち場の席は、このコマは空けたまま
    @busy = {} # staff => [group, post, slot_type]
    @closed_seats = Set.new
    present.each do |staff|
      change = @changes[[ staff.id, time_key ]]
      next unless change

      # まとまりの外の配置場所(どこにも組み込まない必要な時間の配置場所。OpenPostFiller)から抜けた変更は、その配置場所を
      # 空けたままにする(OpenPostFiller が空ける)。まとまりの席は閉じない
      outside = change.vacated_post_id && @seats_by_group.values.flatten.none? { |seat| seat.post.id == change.vacated_post_id }
      # 空ける席: 持ち場の人なら自分の席。休憩回しの人は、変えたときに入っていた配置場所(vacated_post_id)の席を1つ
      home = outside ? nil : home_seat(staff, t)
      home = nil unless home && @active_seats.include?(home)
      home ||= free_seats(t, filled).find { |seat| seat.post.id == change.vacated_post_id } if change.vacated_post_id && !outside
      @closed_seats << home if home
      change.update_column(:vacated_post_id, home.post.id) if home && change.vacated_post_id != home.post.id
      if change.off_duty?
        @busy[staff] = [ nil, nil, change.slot_type.to_sym ]
      else
        seat = free_seats(t, filled).find { |s| s.post.id == change.post_id }
        filled[seat] = staff if seat
        # まとまりの外の配置場所へ回したコマは、その人の班の表に書く(write_memberships。ほかの班を作り直しても消えないように)
        @busy[staff] = [ seat&.group, change.post, :duty ]
      end
    end

    # 2. 休ませる人を決める(休憩が少ない人、続けて長く働いている人から)
    available = present.reject { |staff| @busy.key?(staff) }
    seats_to_fill = free_seats(t, filled)
    rest_count = [ available.size - seats_to_fill.size, 0 ].max
    # 来たばかりの人(このコマから入る人)は、ほかの人より後に休ませる(来てすぐ休憩に入らない)
    order = available.sort_by { |staff| [ @arrived_now.include?(staff.id) ? 1 : 0, @rests[staff.id], -@streak[staff.id], rest_order(staff, t) ] }
    resting = order.first(rest_count)
    workers = available - resting

    # 3. 持ち場の人は、空いていれば自分の班の巡回順序どおりの席へ(必要な時間の外の席なら、休憩回しと同じに空いた席へ)
    floaters = []
    workers.each do |staff|
      seat = home_seat(staff, t)
      # (マスの変更で空けたままにする席には、持ち場の人も入れない)
      if seat && @active_seats.include?(seat) && !filled.key?(seat) && !@closed_seats.include?(seat)
        filled[seat] = staff
      else
        floaters << staff
      end
    end

    # 持ち場の人で自分の席が無い人(必要な時間の外の席に当たった人)は、まず自分の班の空いた席へ(資格が足りる・NGペアの
    # 相手がいない席だけ)。ほかの班の席へは、自分の班に空いた席が無いときだけ回る(作り手の決め 2026-12-01。
    # 本番で、弁天門の持ち場の人が池之端門の席へ何度も回り、池之端門の人に見えていた)
    floaters.select { |staff| @home_group[staff.id] }.each do |staff|
      seat = free_seats(t, filled).select { |s| s.group == @home_group[staff.id] && fit_cost(staff, s, filled) < 1000 && seat_qualified?(staff, s) }
                                  .min_by { |s| fit_cost(staff, s, filled) }
      next unless seat

      filled[seat] = staff
      floaters.delete(staff)
    end

    # 4. 空いた席を、休憩回しの人で埋める(資格が要る席から先に)
    free_seats(t, filled).sort_by { |seat| requirement_for(seat.post).empty? ? 1 : 0 }.each do |seat|
      staff = floaters.min_by { |candidate| fit_cost(candidate, seat, filled) }
      next unless staff

      filled[seat] = staff
      floaters.delete(staff)
    end
    fill_by_rank!(filled, time_key)
    resting.concat(floaters) # 席が足りずに余った人は休憩
    satisfy_qualifications!(filled, resting)
    keep_caution_off_important!(filled, resting, t)
    keep_ng_pairs_apart!(filled, resting, t)

    filled.each { |seat, staff| record(staff, seat.group, seat.post, :duty, start_time, end_time, seat) }
    @busy.each do |staff, (group, post, slot_type)|
      next if filled.value?(staff)

      record(staff, group, post, slot_type, start_time, end_time, nil)
    end
    resting.each { |staff| record(staff, nil, nil, :rest, start_time, end_time, nil) }
  end

  # 1つの班だけで回すとき(record: false)の1コマ(先頭の「1つの班だけで回す」)。
  # 1. 前のコマで順番で回る配置場所にいた人(と「休憩」の印で休んでいた人)は、ローテーション順で次の、このコマで要る
  #    順番で回る配置場所へ進む。要らない配置場所・時間だけの配置場所は飛ばす。先に「休憩」の印があればそこで休み、
  #    順番の最後まで行けば休んでいる人の中へ入る
  #    (順番の先にいる人から決める。同じ席へ2人が進むときは、先にいる人が入り、もう1人はその先へ)
  # 2. 空いた順番で回る配置場所(順番の前から)に、休んでいる人のうち休憩が長く続いている人(同じなら1日の休憩が多い人。
  #    @pick が :total なら逆)を入れる(足した人・遅く来た人は、来たコマで先に入れる。足りなければ「休憩」の印で休んでいる人から)
  # 3. 時間だけの配置場所に、休んでいる人のうち1日の休憩がいちばん多い人を入れる(順番の最後を終えたばかりの人は後回し)
  # 4. 資格者・D の人の入れ替え(satisfy_qualifications!・keep_caution_off_important!)は、ほかの回し方と同じ
  def schedule_cycle_slot_time(t, start_time, end_time)
    from, to = ShiftClock.slot_minute(start_time), ShiftClock.slot_minute(end_time)
    items = @items_by_group[@groups.first]
    @active_seats = @active_groups[t].flat_map { |group| @seats_by_group[group] }.select { |seat| seat.post.needed_between?(from, to) }
    present = present_at(t)
    seed_arrivals(present)

    # 1. ローテーション順で進む先(席・「休憩」の印・nil〈休んでいる人の中〉)
    claimed = {} # 席 => 人
    @cycle_target = @cycle_started ? {} : start_places(present, items)
    if @cycle_started
      present.select { |staff| @position[staff.id] }.sort_by { |staff| -@position[staff.id] }.each do |staff|
        @cycle_target[staff.id] = next_place(items, @position[staff.id]) { |seat| main_seat?(seat) && @active_seats.include?(seat) && !claimed.key?(seat) }
      end
    end
    @cycle_started = true
    @cycle_target.each { |staff_id, place| claimed[place] = staff_id if place.is_a?(Seat) }

    # 時間割のマスの変更(ScheduleOverride の先頭)。変えた人が進むはずだった席は、このコマは空けたまま
    filled = {}
    @busy = {}
    @closed_seats = Set.new
    present.each do |staff|
      change = @changes[[ staff.id, from ]]
      next unless change

      target = @cycle_target.delete(staff.id)
      claimed.delete(target) if target.is_a?(Seat)
      # (まとまりの外の配置場所〈OpenPostFiller〉から抜けた変更は、その配置場所を空けたままにする。班の席は閉じない)
      outside = change.vacated_post_id && @seats_by_group.values.flatten.none? { |seat| seat.post.id == change.vacated_post_id }
      home = target.is_a?(Seat) && !outside ? target : nil
      home ||= free_seats(t, filled).find { |seat| seat.post.id == change.vacated_post_id && !claimed.key?(seat) } if change.vacated_post_id && !outside
      @closed_seats << home if home
      change.update_column(:vacated_post_id, home.post.id) if home && change.vacated_post_id != home.post.id
      if change.off_duty?
        @busy[staff] = [ nil, nil, change.slot_type.to_sym ]
      else
        seat = free_seats(t, filled).select { |s| s.post.id == change.post_id }.min_by { |s| claimed.key?(s) ? 1 : 0 }
        if seat
          # (その席へ進むはずだった人は、休んでいる人の中へ)
          @cycle_target[claimed.delete(seat)] = nil if claimed.key?(seat)
          filled[seat] = staff
        end
        @busy[staff] = [ seat&.group, change.post, :duty ]
      end
    end

    available = present.reject { |staff| @busy.key?(staff) }
    available.each do |staff|
      place = @cycle_target[staff.id]
      filled[place] = staff if place.is_a?(Seat)
    end
    marked = available.select { |staff| @cycle_target[staff.id].is_a?(Mark) }
    pool = available.select { |staff| @cycle_target[staff.id].nil? }
    # 前のコマで順番の最後の配置場所を終えた人(このコマから休憩に入る人)
    finished = pool.select { |staff| @position[staff.id] }.to_set

    # 2. 空いた順番の配置場所に、休んでいる人を入れる(休憩が長く続いている人から。@pick が :total なら1日の休憩が多い人から)
    free_seats(t, filled).select { |seat| main_seat?(seat) }.sort_by(&:position).each do |seat|
      candidates = pool.any? ? pool : marked
      staff = candidates.min_by do |candidate|
        streak, total = -@rest_streak[candidate.id], -@rests[candidate.id]
        [ ng_at?(candidate, seat.post, filled, except: nil) ? 1 : 0, @arrived_now.include?(candidate.id) ? 0 : 1,
          *(@pick == :total ? [ total, streak ] : [ streak, total ]), rest_order(candidate, t) ]
      end
      fill_cycle_seat(seat, staff, filled, candidates)
    end
    # 3. 時間だけの配置場所には、休んでいる人のうち1日の休憩がいちばん多い人を入れる(余分な仕事なので、休憩の多い人に回す)。
    #    順番の最後を終えたばかりの人は、休んでいる人で足りないときだけ(順番の続き)
    free_seats(t, filled).reject { |seat| main_seat?(seat) }.sort_by(&:position).each do |seat|
      candidates = pool.any? ? pool : marked
      staff = candidates.min_by do |candidate|
        [ ng_at?(candidate, seat.post, filled, except: nil) ? 1 : 0, finished.include?(candidate) ? 1 : 0,
          -@rests[candidate.id], -@rest_streak[candidate.id], rest_order(candidate, t) ]
      end
      fill_cycle_seat(seat, staff, filled, candidates)
    end
    fill_by_rank!(filled, from)
    resting = pool + marked
    satisfy_qualifications!(filled, resting)
    keep_caution_off_important!(filled, resting, t)

    filled.each { |seat, staff| record(staff, seat.group, seat.post, :duty, start_time, end_time, seat) }
    @busy.each do |staff, (group, post, slot_type)|
      next if filled.value?(staff)

      record(staff, group, post, slot_type, start_time, end_time, nil)
    end
    resting.each { |staff| record(staff, nil, nil, :rest, start_time, end_time, nil) }

    # 次のコマのための、ローテーション順の中の位置
    # (時間だけの配置場所に入った人は、休んでいる人の中へ戻る)
    filled.each { |seat, staff| main_seat?(seat) ? @position[staff.id] = seat.position : @position.delete(staff.id) }
    (@busy.keys - filled.values).each { |staff| @position.delete(staff.id) }
    resting.each do |staff|
      place = @cycle_target[staff.id]
      place.is_a?(Mark) ? @position[staff.id] = place.position : @position.delete(staff.id)
    end
  end

  def fill_cycle_seat(seat, staff, filled, candidates)
    return unless staff

    filled[seat] = staff
    candidates.delete(staff)
  end

  # 人が足りないコマ(先頭の「人が足りないコマ」。作り手の決め 2026-12-11 の3回目)。
  # 空いた席より後に埋める順(Post#staffing_rank)の席に人がいれば、その人を空いた席へ移す。
  # 空いた席は埋める順の早い席から(同じ順ならローテーション順の前から)、移す人は埋める順のいちばん遅い席の人から
  # (同じ順なら、資格が足りる人・ローテーション順の後ろの席の人から)。マスの変更で入った人は動かさない。
  # NGペアの相手がいる配置場所へは移さない。資格者・D の人の入れ替えは、このあと(satisfy_qualifications! など)。
  # 最後まで空いた席は「入れる人がいません」と知らせる
  def fill_by_rank!(filled, from)
    free_seats(nil, filled).sort_by { |seat| [ seat.post.staffing_rank, @active_seats.index(seat) ] }.each do |seat|
      donor = filled.select do |other, staff|
        other.post.staffing_rank > seat.post.staffing_rank && !@busy.key?(staff) && !ng_at?(staff, seat.post, filled, except: nil)
      end.max_by { |other, staff| [ other.post.staffing_rank, seat_qualified?(staff, seat) ? 1 : 0, @active_seats.index(other) ] }
      next unless donor

      other, staff = donor
      filled.delete(other)
      filled[seat] = staff
    end
    free_seats(nil, filled).each { |seat| @warnings << "#{ShiftClock.label(from)} の「#{seat.post.name}」に入れる人がいません" }
  end

  # ローテーション順で、位置 from_position の次に進む先。先に「休憩」の印があればその印、
  # 入れる席(usable)があればその席、順番の最後まで行けば nil(休んでいる人の中へ)
  def next_place(items, from_position)
    items.drop(from_position + 1).find { |item| item.is_a?(Mark) || yield(item) }
  end

  # 1つの班だけで回すときの1コマ目の回り始め。一日中の配置場所だけのローテーション(RotationScheduleGenerator)と同じ並び:
  # このコマで要る席と「休憩」の印を順番どおりに並べ、余った人の分の休憩を後ろに足して、配置の画面の配置どおりの席から、
  # 配置が無ければ評価の順に (0 − 番号) の役割から始める。休憩の役割の人は、休憩が続いている数も同じにする
  # (後ろの休憩ほど長く休んでいるので、次に順番の最初の配置場所へ入る)
  def start_places(present, items)
    roles = items.select { |item| item.is_a?(Mark) || (main_seat?(item) && @active_seats.include?(item)) }
    roles += Array.new([ present.size - roles.count { |role| role.is_a?(Seat) }, 0 ].max) { nil }
    return {} if roles.empty?

    by_post = (WorkDay.find_by(date: @date)&.assignments || {}).to_h { |post_id, ids| [ post_id.to_s.to_i, Array(ids).map(&:to_i) ] }
    starts = {}
    roles.each_with_index do |role, index|
      next unless role.is_a?(Seat)

      staff = present.find { |s| !starts.key?(s) && by_post.fetch(role.post.id, []).include?(s.id) }
      starts[staff] = index if staff
    end
    if starts.empty?
      present.each_with_index { |staff, i| starts[staff] = (-i) % roles.size }
    else
      free = (0...roles.size).reject { |index| starts.value?(index) }
      (present - starts.keys).zip(free).each { |staff, index| starts[staff] = index if index }
    end

    starts.to_h do |staff, index|
      unless roles[index].is_a?(Seat)
        resting = (1...roles.size).take_while { |back| !roles[(index - back) % roles.size].is_a?(Seat) }.size
        @rest_streak[staff.id] = resting
      end
      [ staff.id, roles[index] ]
    end
  end

  # 資格が必要な持ち場に、そのコマで資格者が足りなければ入れ替える。
  # まず働いている人どうしで席を入れ替え、それでも足りなければ休憩中の資格者と交代する
  # (交代するのは、休憩の差が広がらないときだけ。swap_in_qualified!)。
  # NGペアが同じ持ち場になる入れ替えはしない
  def satisfy_qualifications!(filled, resting)
    @seats_by_group.values.flatten.map(&:post).uniq.each do |post|
      requirement_for(post).each do |req|
        loop do
          seats = filled.keys.select { |seat| seat.post.id == post.id }
          break if seats.count { |seat| qualified?(filled[seat], req) } >= req.required_count

          target = seats.find { |seat| !qualified?(filled[seat], req) && !@busy.key?(filled[seat]) }
          break unless target && swap_in_qualified!(filled, resting, target, req)
        end
      end
    end
  end

  def swap_in_qualified!(filled, resting, target, req)
    out = filled[target]
    donor = filled.find do |seat, staff|
      seat.post.id != target.post.id && !@busy.key?(staff) && qualified?(staff, req) &&
        # 相手の持ち場の資格者が減る入れ替えはしない(入れ替わりに入る人がその資格を持っていれば減らない)
        requirement_for(seat.post).none? { |r| qualified?(staff, r) && !qualified?(out, r) && qualified_count(filled, seat.post, r) <= r.required_count } &&
        !ng_at?(staff, target.post, filled, except: out) && !ng_at?(out, seat.post, filled, except: staff)
    end
    if donor
      seat, staff = donor
      filled[seat] = out
      filled[target] = staff
      return true
    end

    # 休憩中の資格者と入れ替えるのは、その資格者のこれまでの休憩が入れ替える相手と同じか多いときだけ
    # (差はコマ1つまで。次のコマからは休憩の少ない人から休ませるので、資格者の休憩は後で戻る)。
    # 資格者が1人でも休憩は回し、その休憩のあいだは資格の無い人が入る
    # (時間割の画面で知らせる。QualificationShortageBook。決まりは RotationScheduleGenerator の先頭と同じ)
    stand_in = resting.select do |staff|
      !@busy.key?(staff) && qualified?(staff, req) && !ng_at?(staff, target.post, filled, except: out) && @rests[staff.id] >= @rests[out.id]
    end.min_by { |staff| -@rests[staff.id] }
    return false unless stand_in

    resting.delete(stand_in)
    resting << out
    filled[target] = stand_in
    true
  end

  # 休憩回しで入った評価 D(要注意人物)の人が重要な配置場所の席にいれば、ほかの人と入れ替える
  # (StaffAllocator の「重要な配置場所に D の人を入れない」を、休憩回しの人にも守る。標準が現場全体になり、
  # 休憩回しの人が重要な配置場所へ入ることが増えたため)。
  # 1. 重要でない配置場所に休憩回しで入っている、D でない人と席を入れ替える
  # 2. それでもだめなら、休憩中の D でない人と入れ替える(その人のこれまでの休憩が D の人と同じか多いときだけ。
  #    資格者の入れ替え swap_in_qualified! と同じく、休憩の差を広げない)
  # 重要な配置場所は StaffAllocator と同じく、重要な配置場所を1つでも含むローテーションなら、その配置場所すべて(guarded?)。
  # 持ち場の人(自分の席にいる人)は動かさない。資格者が減る入れ替え・NGペアが同じ持ち場になる
  # 入れ替えはしない。入れ替えられなければそのまま(配置の画面で知らせる。RotationsHelper の重要な配置場所の知らせ)
  def keep_caution_off_important!(filled, resting, t)
    filled.to_a.each do |seat, staff|
      next unless filled[seat] == staff && staff.caution? && guarded?(seat)
      next if @busy.key?(staff) || home_seat(staff, t) == seat

      donor = filled.find do |other_seat, other|
        !guarded?(other_seat) && !other.caution? && !@busy.key?(other) && home_seat(other, t) != other_seat &&
          swappable?(other, staff, seat, filled) && swappable?(staff, other, other_seat, filled)
      end
      if donor
        other_seat, other = donor
        filled[seat] = other
        filled[other_seat] = staff
        next
      end

      stand_in = resting.select do |other|
        !other.caution? && !@busy.key?(other) && @rests[other.id] >= @rests[staff.id] && swappable?(other, staff, seat, filled)
      end.max_by { |other| @rests[other.id] }
      next unless stand_in

      resting.delete(stand_in)
      resting << staff
      filled[seat] = stand_in
    end
  end

  # 同じ配置場所に入ってしまった NGペアの1人を、ほかの人と入れ替える(現場全体で回すとき)。
  # 持ち場の人は巡回順序どおりの席へ先に入るので、必要人数が2人以上の配置場所では、同じローテーションの NGペアの2人が
  # 同じコマに並ぶことがある(2026-12-27 に見本の現場の正面ゲートで見つかった)。
  # 1. ほかの配置場所にいる人と席を入れ替える(同じローテーションの人・休憩回しの人から先に。休憩は変わらない)
  # 2. それでもだめなら、休憩中の人と入れ替える(これまでの休憩がいちばん多い人から)
  # マスの変更で入った人は動かさない。資格者が減る入れ替え・D の人が重要な配置場所に入る入れ替えはしない。
  # 入れ替えられなければそのまま
  def keep_ng_pairs_apart!(filled, resting, t)
    return if @ng_pairs.empty?

    filled.to_a.each do |seat, staff|
      next unless filled[seat] == staff && !@busy.key?(staff) && ng_at?(staff, seat.post, filled, except: nil)

      donor = filled.select do |other_seat, other|
        other_seat.post.id != seat.post.id && !@busy.key?(other) &&
          ng_swappable?(other, staff, seat, filled) && ng_swappable?(staff, other, other_seat, filled)
      end.min_by { |other_seat, other| [ other_seat.group == seat.group ? 0 : 1, home_seat(other, t) == other_seat ? 1 : 0, @active_seats.index(other_seat) ] }
      if donor
        other_seat, other = donor
        filled[seat] = other
        filled[other_seat] = staff
        next
      end

      stand_in = resting.select { |other| !@busy.key?(other) && ng_swappable?(other, staff, seat, filled) }
                        .min_by { |other| [ -@rests[other.id], rest_order(other, t) ] }
      next unless stand_in

      resting.delete(stand_in)
      resting << staff
      filled[seat] = stand_in
    end
  end

  def ng_swappable?(staff, out, seat, filled) = !(staff.caution? && guarded?(seat)) && swappable?(staff, out, seat, filled)

  def guarded?(seat) = (@guarded ||= {}).fetch(seat.group.id) { @guarded[seat.group.id] = @seats_by_group[seat.group].any? { |s| s.post.important? } }

  # staff を、今 out がいる席(seat)へ入れてよいか(NGペアの相手がいない・その持ち場の資格者が減らない)
  def swappable?(staff, out, seat, filled)
    return false if ng_at?(staff, seat.post, filled, except: out)

    requirement_for(seat.post).all? { |req| qualified?(staff, req) || !qualified?(out, req) }
  end

  def qualified?(staff, req) = @qualification_book.qualified?(staff, req.qualification_id)

  def qualified_count(filled, post, req) = filled.count { |seat, staff| seat.post.id == post.id && qualified?(staff, req) }

  def ng_at?(staff, post, filled, except:)
    filled.any? { |seat, other| seat.post.id == post.id && other != except && @ng_pairs.include?([ staff.id, other.id ]) }
  end

  # 空いている席(必要な時間の外の配置場所の席と、マスの変更で空けたままにする席は数えない)
  # (そのコマに動いている班の席だけ)
  def free_seats(_t, filled) = @active_seats.reject { |seat| filled.key?(seat) || @closed_seats&.include?(seat) }

  # 今までの生成と同じ向きで、時間が進むほど巡回順序を前へ進む
  def home_seat(staff, t)
    # 1つの班だけで回すときは、このコマにローテーション順で進んだ席(schedule_cycle_slot_time)
    return (@cycle_target[staff.id] if @cycle_target[staff.id].is_a?(Seat)) unless @record

    group = @home_group[staff.id]
    return unless group

    seats = @seats_by_group[group]
    index = @regulars[group].index(staff)
    seats[(t - @start_offsets.fetch(group, []).fetch(index, index)) % seats.size]
  end

  # 持ち場の人が、班の最初のコマで配置の画面の配置(WorkDay#assignments)どおりの席に入るよう、回り始めの位置を決める
  # (RotationScheduleGenerator の先頭の「配置どおりに始める」と同じ)。持ち場の人を、配置にいる人から順に並べ直し、
  # @start_offsets[班][並びの番号] に回り始めの位置を入れる(席 = seats[(コマ - 位置) % 席の数])。
  # 配置に無い持ち場の人は、残りの位置へ。配置が無ければ並んだ順(今までどおり)
  def order_regulars_by_assignment!
    @start_offsets = {}
    source = WorkDay.find_by(date: @date)&.assignments || {}
    by_post = source.to_h { |post_id, ids| [ post_id.to_s.to_i, Array(ids).map(&:to_i) ] }
    return if by_post.empty?

    @regulars.each do |group, regulars|
      seats = @seats_by_group[group]
      next if seats.empty? || regulars.empty?

      first_t = @active_groups.index { |active| active.include?(group) } || 0
      matched = {} # 持ち場の人 => 回り始めの位置
      seats.each_with_index do |seat, seat_index|
        staff = regulars.find { |r| !matched.key?(r) && by_post.fetch(seat.post.id, []).include?(r.id) }
        matched[staff] = (first_t - seat_index) % seats.size if staff
      end
      next if matched.empty?

      rest = regulars - matched.keys
      free = (0...seats.size).reject { |offset| matched.value?(offset) }
      @regulars[group] = matched.keys + rest
      @start_offsets[group] = matched.values + free.first(rest.size)
    end
  end

  # 同じ休憩数・同じ連続勤務の人どうしは、時間ごとに順番をずらして休ませる
  def rest_order(staff, t) = (@people.index(staff) - t) % @people.size

  def requirement_for(post) = @requirements.fetch(post.id, [])

  # その席の資格(Qualification の決まり)を、その人が全部持っているか
  def seat_qualified?(staff, seat) = requirement_for(seat.post).all? { |req| @qualification_book.qualified?(staff, req.qualification_id) }

  def fit_cost(staff, seat, filled)
    cost = 0
    previous = @previous_seat[staff.id]
    cost -= 100 if previous == seat
    cost -= 10 if previous&.group == seat.group
    requirement_for(seat.post).each do |req|
      cost += @qualification_book.qualified?(staff, req.qualification_id) ? -50 : 50
    end
    partners = filled.select { |other_seat, _| other_seat.post.id == seat.post.id }.values
    cost += 1000 if partners.any? { |other| @ng_pairs.include?([ staff.id, other.id ]) }
    cost
  end

  def record(staff, group, post, slot_type, start_time, end_time, seat)
    # 待機も休憩として数える(RestSummary と同じ)
    if slot_type == :rest || slot_type == :standby
      @rests[staff.id] += 1
      @rest_streak[staff.id] += 1
      @streak[staff.id] = 0
      @previous_seat.delete(staff.id)
    else
      @streak[staff.id] += 1
      @rest_streak[staff.id] = 0
      @previous_seat[staff.id] = seat
    end
    @slots_written[staff.id] << { group:, post:, slot_type:, start_time:, end_time: }
  end

  # 残した前のコマを、これまでの休憩・続けて働いた数・前の席として読み込む(書き直しはしない)
  # 1つの班だけで回すときは、ローテーション順の中の位置も読み込む(休憩のコマは、前の位置の次が「休憩」の印ならその印)
  def replay_kept(slots)
    @cycle_started = true
    taken = Set.new
    slots.sort_by { |slot| slot.duty? ? 0 : 1 }.each do |slot|
      next unless @people.any? { |person| person.id == slot.staff_id }

      id = slot.staff_id
      @seen << id
      if slot.duty?
        seats = @seats_by_group[@groups.find { |group| group.id == slot.rotation_group_id }] || []
        @streak[id] += 1
        @rest_streak[id] = 0
        @previous_seat[id] = seats.find { |seat| seat.post.id == slot.post_id && !taken.include?(seat) }
        taken << @previous_seat[id] if @previous_seat[id]
        @previous_seat[id] ? @position[id] = @previous_seat[id].position : @position.delete(id)
      else
        @rests[id] += 1
        @rest_streak[id] += 1
        @streak[id] = 0
        @previous_seat.delete(id)
        replay_rest_position(id, slot)
      end
    end
  end

  def replay_rest_position(staff_id, slot)
    return if @record

    from = @position[staff_id]
    place = from && next_place(@items_by_group[@groups.first], from) { |seat| main_seat?(seat) && seat.post.needed_between?(slot.start_minute, slot.end_minute) }
    place.is_a?(Mark) ? @position[staff_id] = place.position : @position.delete(staff_id)
  end

  # 途中から時間割に入る人(足した人・遅く来た人)のこれまでの休憩を、そのコマにいる前からの人の
  # いちばん少ない数にそろえる(来てすぐ休憩に入らないように)
  # このコマから入る人は @arrived_now に入れ、このコマでは休ませない順にする(schedule_slot_time)
  def seed_arrivals(present)
    seen = present.select { |staff| @seen.include?(staff.id) }
    least = seen.map { |staff| @rests[staff.id] }.min
    @arrived_now = Set.new
    present.each do |staff|
      next if @seen.include?(staff.id)

      if least
        @rests[staff.id] = least
        @arrived_now << staff.id
      end
      @seen << staff.id
    end
  end

  # 休憩のコマは、持ち場の人は自分の班に、休憩回しの人はその日いちばん多く入った班に書く
  # (来た時刻から後だけ組み直したときは、前のコマに出ている人も班のメンバーに残す)
  # 班のメンバーは、持ち場の人なら自分の班だけ(ほかの班の席へ回ったコマがあっても、その班のメンバーにはしない。
  # 人ごとの表で、ほかの班の見出しの下に並ばないように。作り手の決め 2026-12-01)。休憩回しの人は、今までどおり入った席の班
  def write_memberships
    members = Hash.new { |h, k| h[k] = [] }
    @kept_slots.each do |slot|
      members[@home_group[slot.staff_id] || @groups.find { |group| group.id == slot.rotation_group_id }] << slot.staff_id
    end
    rows = []
    @slots_written.each do |staff_id, slots|
      staff = @people.find { |person| person.id == staff_id }
      busiest = slots.filter_map { |slot| slot[:group] }.tally.max_by(&:last)&.first
      rest_group = @home_group[staff_id] || busiest || @groups.first

      slots.each do |slot|
        group = slot[:group] || rest_group
        rows << { rotation_group: group, work_date: @date, staff:, post: slot[:post], start_time: slot[:start_time],
                  end_time: slot[:end_time], next_day: ShiftClock.next_day?(slot[:start_time]), slot_type: slot[:slot_type] }
        members[@home_group[staff_id] || group] << staff.id
      end
    end
    # コマはまとめて書く(ScheduleSlot.insert_built!)
    ScheduleSlot.insert_built!(rows)
    @groups.each { |group| group.set_staffs_on!(@date, members[group].uniq) }
  end
end
