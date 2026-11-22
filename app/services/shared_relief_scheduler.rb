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
# 自動配置の画面の休憩の見込み(RestForecast)は、まとまり全体の「(人数 − 必要人数) ÷ 人数」で出す
# (重なっていない時間の分だけ、実際の時間割とは少しずれる)。
# 余った人をどのまとまりに何人付けるかは、まとまり(と、どこともそろわないローテーション・交代ありの配置)ごとの
# 「人数 ÷ 必要人数」がいちばん小さい所へ1人ずつ足して決める(RotationScheduleGenerator.distribute_relievers!)。
# 休憩の割合は (人数 − 必要人数) ÷ 人数 なので、こうすると休憩の割合がまとまりどうしでもなるべくそろう
# (休憩はコマの数で数えるが、コマの長さが違っても、割合がそろえば1日の休憩の時間もそろう)。
# どことも刻みがそろわない交代ありの配置は、共有する相手がいないので、今までどおりその配置場所の中で回す
# (余った人が付けば、その人と交代で休む)。
# 次の段階(ROADMAP 2-16 の2)で、交代ありの配置ごとに「休憩に入る休憩回し」(現場全体/◯◯ローテーション)を
# 選べるようにする。そのときは shared_bundles の束ね方を、配置場所ごとの選び方で分ければよい。
#
# ■ 休憩に入る休憩回しを選んだ交代ありの配置(Post#relief_rotation_group。ROADMAP 2-16 の2。作り手の決め 2026-11-21)
# 交代ありの配置ごとに、休憩に入る休憩回しを「現場全体」(既定。選ばない)か「◯◯ローテーション」から選べる
# (近いところどうし。移動が少なくなるように)。
# - ローテーションを選んだ交代ありの配置は、そのローテーションと1つのまとまりになり、そのローテーションの休憩回しだけが入る。
#   選ばれたローテーションも、選んだ交代ありの配置とだけ休憩回しを共有する(現場全体のまとまりから外れる。
#   ほかのまとまりの休憩回しは、そのローテーションにも選んだ配置場所にも入らない)
# - 選んだローテーションと共有できない(交代間隔が違う・区切りの時刻がずれる)日は、その交代ありの配置の中だけで回す
#   (選んだことを守り、ほかの休憩回しは入れない。余った人の振り分けで、ほかと同じく人数に合わせて人が付く)。
#   relief_choice_warnings で知らせる
# - 選んだローテーションがその日動いていない(時間割を作らない)日は、選んでいないのと同じ(現場全体)に扱う。
#   毎日の必要・不要で変わることなので、休憩が無くならないほうに倒す(relief_choice_warnings で知らせる)
# - 現場の設定が「ローテーションごと・配置場所ごとに付ける」でも、選んだローテーションとは1つのまとまりにする
#   (選んだ交代ありの配置は、そのローテーションの中の配置場所として扱う)。選んでいない交代ありの配置は今までどおり
#   その中だけで回す。選んだローテーションがその日動いていなければ、その中だけで回す
# - 選べるのは、同じ現場の「複数の配置場所を回る」ローテーションだけ(Post の検証)。ローテーションを消すと「現場全体」に戻る
#
# コマごとに
#   1. これまでの休憩がいちばん少ない人から休ませる(全員の休憩がコマ1つ分の差以内にそろう)
#   2. 持ち場の人は自分の班の巡回順序どおりに回る
#   3. 空いた席に、働いている休憩回しの人(と例外配置で席を外された持ち場の人)を入れる
# 資格が要る席に資格者が足りなければ、同じコマの資格者と入れ替える(satisfy_qualifications!)。ただし資格者の休憩は
# 取り上げない(資格者が1人でも休憩は回し、その休憩のあいだは資格の無い人が入る。時間割の画面で知らせる。
# 決まりは RotationScheduleGenerator の先頭と同じ。「配置場所は固定」は下の決まり)。
# 例外配置(ScheduleOverride)で決めた分は先に固定する(休憩・待機にした例外も、そのコマは休ませた数に入れる)。
# 例外で抜けた持ち場の人の席は休憩回しの人で埋めるが、「空けたまま」の例外(ScheduleOverride#keep_open?)の席は
# 埋めない(そのコマはその席が要らない。休ませる人がその分増える)。
#
# 共有するのは、固定配置でなく、上の「共有できる」班どうしだけ(shared_bundles で束ねる)。
# 巡回順序に「休憩」の印がある班も共有する。共有する日は休憩の位置を自動で決めるので、
# 巡回順序の休憩の印は使わず、持ち場を回る順番だけを使う。
#
# ■ 「配置場所は固定」の班(RotationGroup#stays_put?。stay: true で作る)
# 持ち場の人は、その日ずっと自動配置で入った配置場所にいる(巡回順序どおりには回らない)。
# 必要人数を超えた人が休憩回しになり、持ち場の人が休むコマにその席へ入る(D→E→F のように)。
# 休ませる順番は上の 1 と同じ(休憩の少ない人から。休憩回しの人も順番に休む)。
# - 持ち場の人を休ませるのは、その席に入れる休憩回しの人がいるときだけ。資格が必要な席には
#   資格者を、NGペアの相手がいる持ち場には入れない人を入れない。入れる人がいなければ、その人は
#   休まずに持ち場に残り、ほかの人が休む(資格者がいなければ、その席の人は休憩に入れない。
#   stay_warnings で知らせる)
# - 休憩回しの人は、入った回数の少ない配置場所へ先に入る(入る配置場所が偏らないように)
# - 「配置場所は固定」の班が2つ以上あれば、休憩回しの人はそれらの班で共有する。ただし
#   コマの刻み(交代間隔・始業・終業)がそろう班どうしだけ。そろわない班は別のまとまりにして、
#   休憩回しの人を班の人数に合わせて振り分ける(stay_bundles。stay_warnings で知らせる)
# - 現場の設定(Site#shared_relief)には関係なく使い、「複数の配置場所を回る」班とは共有しない
# - その日の記録は WorkDay#shared_relief の "stay"(まとまりごとに group_ids・regulars・
#   reliever_ids・homes(持ち場の人 => 配置場所ID))に残し、作り直すときに使う
class SharedReliefScheduler
  Seat = Struct.new(:group, :post, :index, keyword_init: true)

  # groups: 共有する RotationGroup
  # regulars: { group_id => [スタッフ, ...] } 各班の持ち場の人(評価が高い順)
  # relievers: 休憩回しの人
  # 班のメンバー(staffs_on)に、どちらにも入っていない人がいれば(あとから班に加えた人など)、
  # 休憩回しの人として扱う
  # stay: true なら「配置場所は固定」で作る。homes: { スタッフID => 配置場所ID } 持ち場の人が入る配置場所
  # (自動配置の結果。無い人は空いている席に入る)
  def initialize(groups, regulars:, relievers:, date: Current.work_date, stay: false, homes: {})
    @groups = groups.sort_by(&:id)
    @date = date
    @given_regulars = regulars.transform_keys(&:to_i)
    @relievers = relievers.uniq
    @stay = stay
    @homes = homes.to_h { |staff_id, post_id| [ staff_id.to_i, post_id.to_i ] }
    @warnings = []
  end

  attr_reader :warnings

  class << self
    # 時間割を作る班のうち、休憩回しを共有するまとまり([[班, ...], ...])。固定配置でない班を、
    # 共有できるものどうしで束ねる(2つ以上そろうものだけ。大きいまとまりから)。
    # 交代ありの配置が「休憩に入る休憩回し」にローテーションを選んでいれば、そのローテーションと一緒の
    # まとまりにする(先頭の「休憩に入る休憩回しを選んだ交代ありの配置」)。
    # 現場の設定で「ローテーションごと・配置場所ごとに付ける」にしているときは、その選んだ分のまとまりだけを返す
    def shared_bundles(groups, date)
      # 「配置場所は固定」の班は、ここでは共有しない(stay_bundles で別に束ねる)
      eligible = groups.reject { |group| group.fixed? || group.stays_put? }.uniq
      slots = eligible.to_h { |group| [ group, minute_slots(group, date) ] }.reject { |_, list| list.empty? }
      choices = relief_choices(slots.keys, slots)
      local = choices[:joined].group_by(&:last).map { |rotation, pairs| [ rotation, *pairs.map(&:first) ] }
      others = slots.keys - local.flatten - choices[:alone]
      bundles = enabled?(groups) ? bundle_shareable(others, date) : []
      (bundles + local).select { |bundle| bundle.size >= 2 }.sort_by { |bundle| [ -bundle.size, bundle.map(&:id).compact.min.to_i ] }
    end

    # 交代ありの配置の「休憩に入る休憩回し」(Post#relief_rotation_group)の、その日の扱い。
    # groups: その日に時間割を作る班。slots: 班 => minute_slots
    # 戻り値: { joined: [[交代ありの配置の班, ローテーション], ...](一緒のまとまりにする),
    #          alone: [交代ありの配置の班, ...](選んだローテーションと共有できないので、その中だけで回す),
    #          unmatched: [[交代ありの配置の班, ローテーション], ...](alone の理由),
    #          idle: [[交代ありの配置の班, ローテーションID], ...](選んだローテーションがその日動いていない。現場全体の扱い) }
    def relief_choices(groups, slots)
      result = { joined: [], alone: [], unmatched: [], idle: [] }
      groups.each do |group|
        target_id = relief_target_id(group)
        next unless target_id

        rotation = groups.find { |other| other.id == target_id && other.multi_post? }
        if rotation.nil?
          result[:idle] << [ group, target_id ]
        elsif shareable?(slots[group], slots[rotation])
          result[:joined] << [ group, rotation ]
        else
          result[:alone] << group
          result[:unmatched] << [ group, rotation ]
        end
      end
      result
    end

    # 交代ありの配置の班が選んでいる「休憩に入る休憩回し」のローテーションID(選んでいなければ nil=現場全体)。
    # 交代ありの配置の班は配置場所と同じ名前で作る(RotationGroup.for_post!)ので、まだ保存していない班
    # (自動配置の画面の見込み RestForecast が使う)は名前で配置場所を引く
    def relief_target_id(group)
      return unless group.single_post?

      post = group.persisted? ? group.posts.first : Post.for_rotation.find_by(name: group.name)
      post&.relief_rotation_group_id
    end

    # 「休憩に入る休憩回し」の選び方のために、思ったとおりに回らない交代ありの配置の知らせ(時間割の画面で出す)。
    # groups はその日の時間割に出ている班
    def relief_choice_warnings(groups, date)
      eligible = groups.reject { |group| group.fixed? || group.stays_put? }.uniq
      slots = eligible.to_h { |group| [ group, minute_slots(group, date) ] }.reject { |_, list| list.empty? }
      choices = relief_choices(slots.keys, slots)
      warnings = choices[:unmatched].map do |group, rotation|
        "「#{group.name}」は「#{rotation.name}」ローテーションの休憩回しが入る配置場所にしていますが、交代間隔かコマの区切りの時刻が違うため、" \
          "「#{rotation.name}」の休憩回しが入れません。「#{group.name}」の中だけで休憩を回しています。交代間隔と区切りの時刻をそろえてください。"
      end
      names = RotationGroup.where(id: choices[:idle].map(&:last)).pluck(:id, :name).to_h
      warnings + choices[:idle].filter_map do |group, target_id|
        next unless names[target_id]

        instead = enabled?(groups) ? "現場全体の休憩回しが入ります" : "「#{group.name}」の中だけで休憩を回しています"
        "「#{group.name}」は「#{names[target_id]}」ローテーションの休憩回しが入る配置場所にしていますが、この日は「#{names[target_id]}」の時間割が無いため、#{instead}。"
      end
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

    # 休憩回しの登録の画面(ReliefSettingsController)で、ローテーションの休憩回しが交代ありの配置に入れるか。
    # rotation・post: [班, minute_slots]。relief_choices と同じ shareable? で見る(画面と時間割の結果をそろえる)。
    # 入れれば nil。入れなければ :hours(勤務時間が重ならない)・:interval(交代間隔が違う)・:grid(区切りの時刻がずれる)。
    # コマが作れない班は決められないので nil
    def relief_misfit(rotation, post)
      (rotation_group, a), (post_group, b) = rotation, post
      return if a.empty? || b.empty? || shareable?(a, b)
      return :hours unless hours_cross?(a, b)

      rotation_group.slot_duration_minutes == post_group.slot_duration_minutes ? :grid : :interval
    end

    # 休憩回しを共有する班(まとまりを問わず)
    def shared_groups(groups, date) = shared_bundles(groups, date).flatten

    # 班のコマの刻み([[開始, 終了], ...] を "HH:MM" で)
    def grid(group, date) = RotationScheduleGenerator.new(group, date:).time_slots.map { |a, b| [ a.strftime("%H:%M"), b.strftime("%H:%M") ] }

    # 「配置場所は固定」の班を、コマの刻みが同じものどうしで束ねる(大きいまとまりから)。
    # 1班だけのまとまりも返す(その班の中だけで休憩回しが回る)。コマが作れない班は入れない
    def stay_bundles(groups, date)
      by_grid = groups.select(&:stays_put?).uniq.group_by { |group| grid(group, date) }
      by_grid.delete([])
      by_grid.values.sort_by { |bundle| [ -bundle.size, bundle.map(&:id).min ] }
    end

    # 現場の設定(Site#shared_relief)。入(標準)なら現場全体で休憩をそろえる。切ならローテーションの中だけで回す
    def enabled?(groups) = (groups.filter_map(&:site).first || Current.site)&.shared_relief? || false

    # その日の共有の記録(WorkDay#shared_relief)
    def saved(site_id, date) = WorkDay.unscoped.find_by(site_id:, date:)&.shared_relief.presence || {}

    def save!(site_id, date, value)
      WorkDay.unscoped.find_or_create_by!(site_id:, date:).update!(shared_relief: value)
    end

    def shared_on?(group, date) = shared_record_for(group, date).present? || stay_record_for(group, date).present?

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

    # 休憩回しを共有した日の、休憩回しの人(全部のまとまり)。共有しない日は空
    def shared_reliever_ids(site_id, date) = shared_records(site_id, date).flat_map { |record| Array(record["reliever_ids"]).map(&:to_i) }.to_set

    # 「複数の配置場所を回る」班・交代ありの配置の共有の記録を書く(同じ班が入っている古い記録は置き換える)。
    # 「配置場所は固定」の記録("stay")は残す
    def save_shared!(site_id, date, record)
      drop_shared!(site_id, date, record["group_ids"])
      value = saved(site_id, date)
      save!(site_id, date, value.merge("shared" => shared_records(site_id, date) + [ record ]))
    end

    def drop_shared!(site_id, date, group_ids)
      records = shared_records(site_id, date).reject { |record| (Array(record["group_ids"]) & Array(group_ids)).any? }
      value = saved(site_id, date).except(*LEGACY_KEYS, "shared")
      save!(site_id, date, records.any? ? value.merge("shared" => records) : value)
    end

    # 「配置場所は固定」の班のまとまりごとの記録
    def stay_records(site_id, date) = Array(saved(site_id, date)["stay"])

    def stay_record_for(group, date) = stay_records(group.site_id, date).find { |record| Array(record["group_ids"]).include?(group.id) }

    # まとまりの記録を書く(同じ班が入っている古い記録は置き換える)
    def save_stay!(site_id, date, record)
      drop_stay!(site_id, date, record["group_ids"])
      value = saved(site_id, date)
      save!(site_id, date, value.merge("stay" => Array(value["stay"]) + [ record ]))
    end

    def drop_stay!(site_id, date, group_ids)
      value = saved(site_id, date)
      stays = Array(value["stay"]).reject { |record| (Array(record["group_ids"]) & Array(group_ids)).any? }
      save!(site_id, date, stays.any? ? value.merge("stay" => stays) : value.except("stay"))
    end

    # 時間割の列の入れ替え(StaffDaySwap)のあと、作り直しても元に戻らないよう、
    # 「配置場所は固定」の記録の中の2人(持ち場・休憩回し)も入れ替える
    def swap_in_stay_records!(site_id, date, a, b)
      stays = stay_records(site_id, date)
      return if stays.empty?

      swap = ->(id) { { a => b, b => a }.fetch(id.to_i, id.to_i) }
      people = ->(record) { Array(record["regulars"]).flat_map(&:last).map(&:to_i) + Array(record["reliever_ids"]).map(&:to_i) }
      return unless stays.any? { |record| (people.(record) & [ a.to_i, b.to_i ]).any? }

      stays = stays.map do |record|
        next record if (people.(record) & [ a.to_i, b.to_i ]).empty?

        record.merge("regulars" => Array(record["regulars"]).to_h { |gid, ids| [ gid, ids.map(&swap) ] },
                     "reliever_ids" => Array(record["reliever_ids"]).map(&swap),
                     "homes" => Array(record["homes"]).to_h { |staff_id, post_id| [ swap.(staff_id).to_s, post_id ] })
      end
      save!(site_id, date, saved(site_id, date).merge("stay" => stays))
    end

    # 「配置場所は固定」の班の知らせ(時間割の画面で出す)。groups はその日の時間割に出ている班
    # - 休憩回しの人がいないので、休憩が入らない
    # - 資格が必要な配置場所に入れる資格者が休憩回しにいないので、その配置場所の人は休めない
    # - 休憩回しの人がみんな、その配置場所の誰かとNGペアなので、その配置場所の人は休めない
    # - コマの刻みがほかの「配置場所は固定」の班とそろわないので、休憩回しを共有できない
    # - 資格・NGペアのため入れる人がいず、配置場所が空く時間がある
    def stay_warnings(groups, date)
      stay_groups = groups.select(&:stays_put?)
      return [] if stay_groups.empty?

      site_id = stay_groups.first.site_id
      warnings = []
      stay_records(site_id, date).each do |record|
        bundle = stay_groups.select { |group| Array(record["group_ids"]).include?(group.id) }
        next if bundle.empty?

        names = "「#{bundle.map(&:name).join('」「')}」"
        relievers = Staff.where(id: record["reliever_ids"]).to_a
        if relievers.empty?
          warnings << "#{names}は配置場所が固定ですが、休憩回しの人がいないため休憩が入りません。待機の人を残して（配置場所の必要人数より多く入れて）、時間割を作り直してください。"
          next
        end

        homes = Array(record["homes"]).to_h { |staff_id, post_id| [ staff_id.to_i, post_id.to_i ] }
        posts = bundle.flat_map { |group| group.posts.to_a }.uniq
        requirements = QualificationBook.requirements_by_post(posts.map(&:id))
        people = Staff.where(id: homes.keys + relievers.map(&:id)).to_a
        book = QualificationBook.new(people)
        ng_pairs = NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |x, y| [ [ x, y ], [ y, x ] ] }.to_set
        posts.each do |post|
          keepers = people.select { |staff| homes[staff.id] == post.id }
          next if keepers.empty?

          requirements.fetch(post.id, []).each do |req|
            qualified_keepers = keepers.count { |staff| book.qualified?(staff, req.qualification_id) }
            next if qualified_keepers - 1 >= req.required_count
            next if relievers.any? { |staff| book.qualified?(staff, req.qualification_id) }

            warnings << "「#{post.name}」は資格（#{req.qualification.name}）が要りますが、休憩回しの人に資格者がいないため、「#{post.name}」の人は休憩に入れません。"
          end
          if keepers.size >= 2 && relievers.all? { |staff| keepers.any? { |keeper| ng_pairs.include?([ staff.id, keeper.id ]) } }
            warnings << "「#{post.name}」には休憩回しの人とNGペアの人がいるため、休憩回しの人が入れず、休憩が偏ることがあります。"
          end
        end
      end

      stay_groups.each do |group|
        duty = group.slots_on(date).where(slot_type: :duty).group(:post_id, :start_time, :next_day).count
        times = group.slots_on(date).distinct.pluck(:start_time, :next_day)
        next if times.empty?

        # 「空けたまま」の例外で、そのコマは要らないと決めた席は、足りない人数に数えない
        homes = Array(stay_record_for(group, date)&.dig("homes")).to_h { |staff_id, post_id| [ staff_id.to_i, post_id.to_i ] }
        closed = group.overrides_on(date).select(&:keep_open?).filter_map { |o| [ homes[o.staff_id], o.start_time, o.next_day ] if homes[o.staff_id] && homes[o.staff_id] != o.post_id }.tally
        group.posts.each do |post|
          short = times.select do |time, next_day|
            duty.fetch([ post.id, time, next_day ], 0) + closed.fetch([ post.id, time, next_day ], 0) < (post.required_count.presence || 1)
          end
          next if short.empty?

          labels = short.map { |time, next_day| ShiftClock.with_next_day(time, next_day) }.sort.map { |minute| ShiftClock.label(minute) }
          warnings << "「#{post.name}」は、資格やNGペアのため入れる人がいない時間があり、人が足りません（#{labels.join('、')}）。"
        end
      end

      bundles = stay_bundles(stay_groups, date)
      if bundles.size >= 2
        bundles.drop(1).each do |bundle|
          # 勤務時間が重ならないまとまり(昼と夜勤)は、もともと休憩回しを分け合えないので知らせない
          next unless bundle.any? { |group| bundles.first.any? { |first| first.hours_overlap?(group) } }

          warnings << "「#{bundle.map(&:name).join('」「')}」は、交代の間隔か始業・終業の時間がほかの「配置場所は固定」のローテーション（「#{bundles.first.map(&:name).join('」「')}」）と違うため、休憩回しの人を共有できません。休憩回しの人はローテーションの人数に合わせて分けて回ります。"
        end
      end
      warnings.uniq
    end

    # その日の時間割のうち、交代間隔や時間がほかの班とそろわず、休憩回しを共有できていない班。
    # 固定配置でない班が2つ以上あるときだけ返す(1班だけなら共有する相手がいない)
    def unshared_groups(groups, date)
      return [] unless enabled?(groups)

      candidates = groups.reject { |group| group.fixed? || group.stays_put? }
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
    def regenerate!(group, date)
      record = shared_record_for(group, date)
      return regenerate_stay!(group, date) unless record

      groups = RotationGroup.where(id: record["group_ids"]).to_a
      regulars = Array(record["regulars"]).to_h { |gid, ids| [ gid.to_i, Staff.where(id: ids).index_by(&:id).values_at(*ids).compact ] }
      relievers = Staff.where(id: record["reliever_ids"]).to_a

      bundles = shared_bundles(groups, date)
      if bundles.size == 1 && bundles.first.size == groups.size
        return new(bundles.first, regulars: regulars.slice(*groups.map(&:id)), relievers:, date:).call
      end

      required = ->(gs) { gs.sum { |g| g.posts.sum { |p| p.required_count.presence || 1 } } }
      dropped = groups - bundles.flatten
      units = dropped.map { |g| { groups: [ g ], staffs: regulars.fetch(g.id, []).dup, relievers: [], required: required.([ g ]) } }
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
            success = new(unit[:groups], regulars: regulars.slice(*unit[:groups].map(&:id)), relievers: unit[:relievers], date:).call
            unit[:groups].each { |g| results[g.id] = success }
          else
            g = unit[:groups].first
            g.set_staffs_on!(date, (unit[:staffs] + unit[:relievers]).map(&:id))
            results[g.id] = RotationScheduleGenerator.new(g, date:).call
          end
        end
        raise ActiveRecord::Rollback unless results.fetch(group.id, false)
      end
      results.fetch(group.id, false)
    end

    # 「配置場所は固定」のまとまりの1班を作り直すときは、まとまりごと作り直す。
    # 「複数の配置場所を回る」に変えた班や、コマの刻みを変えてそろわなくなった班は、
    # まとまりから外し、休憩回しの人を人数に合わせて振り分け直す
    def regenerate_stay!(group, date)
      record = stay_record_for(group, date)
      groups = RotationGroup.where(id: record["group_ids"]).to_a
      regulars = Array(record["regulars"]).to_h { |gid, ids| [ gid.to_i, Staff.where(id: ids).index_by(&:id).values_at(*ids).compact ] }
      relievers = Staff.where(id: record["reliever_ids"]).to_a
      homes = record["homes"] || {}

      bundles = stay_bundles(groups, date)
      dropped = groups - bundles.flatten
      required = ->(gs) { gs.sum { |g| g.posts.sum { |p| p.required_count.presence || 1 } } }
      units = dropped.map { |g| { groups: [ g ], staffs: regulars.fetch(g.id, []).dup, relievers: [], required: required.([ g ]) } }
      units += bundles.map { |gs| { groups: gs, staffs: gs.flat_map { |g| regulars.fetch(g.id, []) }, relievers: [], required: required.(gs), bundle: true } }
      relievers.each do |staff|
        unit = units.min_by { |u| (u[:staffs].size + u[:relievers].size).to_f / [ u[:required], 1 ].max }
        unit[:relievers] << staff
      end

      # 作り直しに失敗したら(コマが作れない・例外)、記録も時間割も元に戻す
      results = {}
      # (ほかの保存の途中で呼ばれても、ここだけ戻せるように requires_new)
      ScheduleSlot.transaction(requires_new: true) do
        drop_stay!(group.site_id, date, record["group_ids"])
        units.each do |unit|
          if unit[:bundle]
            success = new(unit[:groups], regulars: regulars.slice(*unit[:groups].map(&:id)), relievers: unit[:relievers], date:, stay: true, homes:).call
            unit[:groups].each { |g| results[g.id] = success }
          else
            g = unit[:groups].first
            g.set_staffs_on!(date, (unit[:staffs] + unit[:relievers]).map(&:id))
            results[g.id] = RotationScheduleGenerator.new(g, date:).call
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
      @groups.each { |group| group.slots_on(@date).destroy_all }
      @time_slots.each_with_index { |(start_time, end_time), t| schedule_slot_time(t, start_time, end_time) }
      write_memberships
      record = { "group_ids" => @groups.map(&:id),
                 "regulars" => @regulars.to_h { |group, staffs| [ group.id.to_s, staffs.map(&:id) ] },
                 "reliever_ids" => @floaters.map(&:id) }
      if @stay
        self.class.save_stay!(@groups.first.site_id, @date, record.merge("homes" => @stay_seat.to_h { |staff_id, seat| [ staff_id.to_s, seat.post.id ] }))
      else
        self.class.save_shared!(@groups.first.site_id, @date, record)
      end
    end
    true
  end

  private

  # まとまりの全部の班のコマを合わせて並べる(先頭の「始業・終業がずれるまとまりの時間割」)。
  # @active_groups[コマの番号] = そのコマに動いている班
  def prepare_time_slots
    by_group = @groups.to_h { |group| [ group, RotationScheduleGenerator.new(group, date: @date).time_slots ] }
    @time_slots = by_group.values.flatten(1).uniq { |a, b| [ ShiftClock.slot_minute(a), ShiftClock.slot_minute(b) ] }.sort_by { |a, _| ShiftClock.slot_minute(a) }
    @active_groups = @time_slots.map do |slot|
      key = slot.map { |time| ShiftClock.slot_minute(time) }
      @groups.select { |group| by_group[group].any? { |pair| pair.map { |time| ShiftClock.slot_minute(time) } == key } }
    end
  end

  # そのコマに時間割に入る人。持ち場の人は自分の班が動いている時間だけ、休憩回しの人は2つ以上の班が動いている時間だけ
  # (1班だけのまとまりでは、その班の時間ずっと)
  def present_at(t)
    active = @active_groups[t]
    floaters_in = active.size >= [ 2, @groups.size ].min
    @people.select { |staff| (group = @home_group[staff.id]) ? active.include?(group) : floaters_in }
  end

  def prepare_people
    @seats_by_group = @groups.to_h { |group| [ group, seats_for(group) ] }
    @regulars = {}
    extras = []
    @stay_seat = {} # 「配置場所は固定」: スタッフID => その日ずっと入る席
    @groups.each do |group|
      given = @given_regulars.fetch(group.id, [])
      seats = @seats_by_group[group]
      if @stay
        @regulars[group], left = place_in_seats(given, seats)
        extras.concat(left)
      else
        @regulars[group] = given.first(seats.size)
        extras.concat(given.drop(seats.size))
      end
    end
    # 班のメンバーなのにどちらにも入っていない人(あとから班に加えた人など)も休憩回しにする。
    # ただし、共有していない班にその日入っている人(共有から外れた班へ配り直した人など)は除く
    known_ids = (@regulars.values.flatten + @relievers + extras).map(&:id)
    elsewhere_ids = RotationGroupStaff.where(work_date: @date).where.not(rotation_group_id: @groups.map(&:id)).pluck(:staff_id)
    extras.concat(@groups.flat_map { |group| group.staffs_on(@date).to_a }.uniq.reject { |staff| known_ids.include?(staff.id) || elsewhere_ids.include?(staff.id) })
    @floaters = (@relievers + extras).uniq
    @people = (@regulars.values.flatten + @floaters).uniq

    @rests = Hash.new(0)
    @streak = Hash.new(0)
    @previous_seat = {}
    @visits = Hash.new { |h, k| h[k] = Hash.new(0) } # スタッフID => { 配置場所ID => 入ったコマ数 }
    @slots_written = Hash.new { |h, k| h[k] = [] }

    @overrides = @groups.flat_map { |group| group.overrides_on(@date).to_a }
      .index_by { |override| [ override.staff_id, override.start_minute ] }
    @requirements = QualificationBook.requirements_by_post(@seats_by_group.values.flatten.map { |seat| seat.post.id }.uniq)
    @qualification_book = QualificationBook.new(@people)
    @ng_pairs = NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set
    swap_caution_relievers! unless @stay
    @home_group = @regulars.flat_map { |group, staffs| staffs.map { |staff| [ staff.id, group ] } }.to_h
  end

  # 休憩回しに評価 D(要注意人物)の人がいて、まとまりに重要な配置場所を含むローテーション(guarded?)があれば、
  # D の人を、重要な配置場所の無いローテーション・交代ありの配置の持ち場の人(D でない人)と入れ替える。
  # 休憩回しの人は、持ち場の人が休むコマにまとまりのどの席へも入るので、そのままだと D の人が重要な配置場所に入る
  # (StaffAllocator の「重要な配置場所に D の人を入れない」を、休憩回しでも守る)。
  # 入れ替えた人は休憩回しになる。資格者が減る入れ替え・NGペアの相手がいるローテーションへの入れ替えはしない。
  # 入れ替える相手がいなければそのまま(自動配置の画面で知らせる。RotationsHelper の重要な配置場所の知らせ)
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

  # 「配置場所は固定」: 持ち場の人を、自動配置で入った配置場所の席へ置く(homes)。
  # 自動配置で決まっていない人は空いている席へ順に置き、席より多い人は休憩回しにする。
  # 空いている席へ置くときも、資格が要る席には資格者だけ、NGペアの相手がいる持ち場には置かない
  # (置けなければ休憩回しにする。その席は休憩回しで入れる人がいなければ空く)
  # 戻り値: [席に置いた人, 余った人]
  def place_in_seats(given, seats)
    open = seats.dup
    placed = []
    given.each do |staff|
      seat = open.find { |s| s.post.id == @homes[staff.id] }
      next unless seat

      @stay_seat[staff.id] = seat
      open.delete(seat)
      placed << staff
    end
    left = []
    book = QualificationBook.new(given)
    requirements = QualificationBook.requirements_by_post(seats.map { |seat| seat.post.id }.uniq)
    ng_pairs = NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set
    (given - placed).each do |staff|
      seat = open.find do |candidate|
        partners = placed.select { |other| @stay_seat[other.id].post.id == candidate.post.id }
        partners.none? { |other| ng_pairs.include?([ staff.id, other.id ]) } &&
          requirements.fetch(candidate.post.id, []).all? do |req|
            book.qualified?(staff, req.qualification_id) || partners.count { |other| book.qualified?(other, req.qualification_id) } >= req.required_count
          end
      end
      open.delete(seat)
      if seat
        @stay_seat[staff.id] = seat
        placed << staff
      else
        left << staff
      end
    end
    [ placed.sort_by { |staff| seats.index(@stay_seat[staff.id]) }, left ]
  end

  # 班の巡回順序から、休憩を除いた席(必要人数ぶん)を並べる
  def seats_for(group)
    posts = group.posts.to_a
    by_id = posts.index_by(&:id)
    group.normalized_sequence_items(posts).filter_map { |item| by_id[item["post_id"]] if item["type"] == "post" }
      .flat_map { |post| Array.new(post.required_count.presence || 1) { post } }
      .each_with_index.map { |post, index| Seat.new(group:, post:, index:) }
  end

  def schedule_slot_time(t, start_time, end_time)
    time_key = ShiftClock.slot_minute(start_time)
    filled = {} # seat => staff
    busy = {}   # staff => [group, post, slot_type]

    # 1. 例外配置で決めた分を先に入れる。
    # 「空けたまま」の例外(ScheduleOverride#keep_open?)で抜けた持ち場の人の席は、このコマは要らないので埋めない
    @closed_seats = Set.new
    @active_seats = @active_groups[t].flat_map { |group| @seats_by_group[group] }
    present = present_at(t)
    present.each do |staff|
      override = @overrides[[ staff.id, time_key ]]
      next unless override

      if override.keep_open? && (seat = home_seat(staff, t)) && seat.post.id != override.post_id
        @closed_seats << seat
      end

      # 休憩・待機にした例外(待機は責任者が ✎ の「待機にする」で決める。休憩の数え方は休憩と同じ)
      if override.rest? || override.standby?
        busy[staff] = [ override.rotation_group, nil, override.slot_type.to_sym ]
      else
        seat = free_seats(t, filled).find { |s| s.post.id == override.post_id }
        filled[seat] = staff if seat
        busy[staff] = [ seat&.group || override.rotation_group, override.post, :duty ]
      end
    end

    # 2. 休ませる人を決める(休憩が少ない人、続けて長く働いている人から)
    available = present.reject { |staff| busy.key?(staff) }
    seats_to_fill = free_seats(t, filled)
    # 「配置場所は固定」では、資格・NGペアで誰も入れない席は空くので、休ませる人数に数えない
    seats_to_fill = seats_to_fill.select { |seat| available.any? { |staff| home_seat(staff, t) == seat || can_cover?(staff, seat, filled) } } if @stay
    rest_count = [ available.size - seats_to_fill.size, 0 ].max
    order = available.sort_by { |staff| [ @rests[staff.id], -@streak[staff.id], rest_order(staff, t) ] }
    resting = @stay ? pick_resting_in_place(order, rest_count, t, filled) : order.first(rest_count)
    workers = available - resting

    # 3. 持ち場の人は、空いていれば自分の班の巡回順序どおりの席へ
    floaters = []
    workers.each do |staff|
      seat = home_seat(staff, t)
      if seat && !filled.key?(seat)
        filled[seat] = staff
      else
        floaters << staff
      end
    end

    # 4. 「配置場所は固定」: 休んだ人の席へ、入れる休憩回しの人を入れる(2 で入れる人がいる人だけ休ませた)
    if @stay
      cover_plan(floaters, resting, t, filled).each do |seat, staff|
        filled[seat] = staff
        floaters.delete(staff)
      end
    end

    # 4. 空いた席を、休憩回しの人で埋める(資格が要る席から先に)。
    # 「配置場所は固定」では、資格・NGペアを守って入れられる人は上で入れたので、残った席は空けて知らせる
    free_seats(t, filled).sort_by { |seat| requirement_for(seat.post).empty? ? 1 : 0 }.each do |seat|
      staff = @stay ? nil : floaters.min_by { |candidate| fit_cost(candidate, seat, filled) }
      if staff
        filled[seat] = staff
        floaters.delete(staff)
      else
        @warnings << "#{ShiftClock.label(time_key)} の「#{seat.post.name}」に入れる人がいません"
      end
    end
    resting.concat(floaters) # 席が足りずに余った人は休憩
    # 「配置場所は固定」では持ち場の人を動かさない(資格は 2・4 で守っている)
    satisfy_qualifications!(filled, resting, busy) unless @stay
    keep_caution_off_important!(filled, resting, busy, t) unless @stay

    filled.each { |seat, staff| record(staff, seat.group, seat.post, :duty, start_time, end_time, seat) }
    busy.each do |staff, (group, post, slot_type)|
      next if filled.value?(staff)

      record(staff, group, post, slot_type, start_time, end_time, nil)
    end
    resting.each { |staff| record(staff, nil, nil, :rest, start_time, end_time, nil) }
  end

  # 資格が必要な持ち場に、そのコマで資格者が足りなければ入れ替える。
  # まず働いている人どうしで席を入れ替え、それでも足りなければ休憩中の資格者と交代する
  # (交代するのは、休憩の差が広がらないときだけ。swap_in_qualified!)。
  # 例外配置で決めた人は動かさない。NGペアが同じ持ち場になる入れ替えはしない
  def satisfy_qualifications!(filled, resting, busy)
    @seats_by_group.values.flatten.map(&:post).uniq.each do |post|
      requirement_for(post).each do |req|
        loop do
          seats = filled.keys.select { |seat| seat.post.id == post.id }
          break if seats.count { |seat| qualified?(filled[seat], req) } >= req.required_count

          target = seats.find { |seat| !qualified?(filled[seat], req) && !busy.key?(filled[seat]) }
          break unless target && swap_in_qualified!(filled, resting, busy, target, req)
        end
      end
    end
  end

  def swap_in_qualified!(filled, resting, busy, target, req)
    out = filled[target]
    donor = filled.find do |seat, staff|
      seat.post.id != target.post.id && !busy.key?(staff) && qualified?(staff, req) &&
        requirement_for(seat.post).none? { |r| qualified?(staff, r) && qualified_count(filled, seat.post, r) <= r.required_count } &&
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
      !busy.key?(staff) && qualified?(staff, req) && !ng_at?(staff, target.post, filled, except: out) && @rests[staff.id] >= @rests[out.id]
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
  # 持ち場の人(自分の席にいる人)と例外配置で決めた人は動かさない。資格者が減る入れ替え・NGペアが同じ持ち場になる
  # 入れ替えはしない。入れ替えられなければそのまま(自動配置の画面で知らせる。RotationsHelper の重要な配置場所の知らせ)
  def keep_caution_off_important!(filled, resting, busy, t)
    filled.to_a.each do |seat, staff|
      next unless filled[seat] == staff && staff.caution? && guarded?(seat)
      next if busy.key?(staff) || home_seat(staff, t) == seat

      donor = filled.find do |other_seat, other|
        !guarded?(other_seat) && !other.caution? && !busy.key?(other) && home_seat(other, t) != other_seat &&
          swappable?(other, staff, seat, filled) && swappable?(staff, other, other_seat, filled)
      end
      if donor
        other_seat, other = donor
        filled[seat] = other
        filled[other_seat] = staff
        next
      end

      stand_in = resting.select do |other|
        !other.caution? && !busy.key?(other) && @rests[other.id] >= @rests[staff.id] && swappable?(other, staff, seat, filled)
      end.max_by { |other| @rests[other.id] }
      next unless stand_in

      resting.delete(stand_in)
      resting << staff
      filled[seat] = stand_in
    end
  end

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

  # 空いている席(「空けたまま」の例外で、このコマは要らない席は数えない)
  # (そのコマに動いている班の席だけ)
  def free_seats(_t, filled) = @active_seats.reject { |seat| filled.key?(seat) || @closed_seats&.include?(seat) }

  # 「配置場所は固定」: 休ませる人を、休憩の少ない順(order)に選ぶ。持ち場の人は、その席に入れる
  # 休憩回しの人が残るときだけ休ませる(入れる人がいなければ、その人は持ち場に残り、次の人を見る)
  def pick_resting_in_place(order, rest_count, t, filled)
    resting = []
    order.each do |staff|
      break if resting.size >= rest_count

      trial = resting + [ staff ]
      resting = trial if cover_plan(order - trial, trial, t, filled, strict: true)
    end
    resting
  end

  # 「配置場所は固定」: 休む持ち場の人の席(と、持ち場の人がいない席)へ、どの休憩回しの人を入れるか。
  # 休む人の席を先に、入れる人どうしを入れ替えながら(資格・NGペアを守って)決める。
  # strict: true のときは、休む人の席が1つでも埋まらなければ nil
  # workers: このコマに働く人(例外配置で決まった人は除く)。持ち場の席が空いている人は持ち場へ、
  # ほかの人(休憩回し)を空いた席へ入れる
  # 戻り値: { 席 => 休憩回しの人 }
  def cover_plan(workers, resting, t, filled, strict: false)
    working_home = workers.filter_map { |staff| (seat = home_seat(staff, t)) && !filled.key?(seat) ? [ seat, staff ] : nil }.to_h
    floaters = workers - working_home.values
    base = filled.merge(working_home)
    vacated = resting.filter_map { |staff| (seat = home_seat(staff, t)) && !base.key?(seat) ? seat : nil }
    others = free_seats(t, base) - vacated
    owner = {} # 休憩回しの人 => 席
    vacated.each do |seat|
      matched = cover_seat(seat, floaters, base, owner, Set.new)
      return nil if strict && !matched
    end
    others.each { |seat| cover_seat(seat, floaters, base, owner, Set.new) }
    plan = drop_conflicts(owner.invert, base, vacated)
    return nil if strict && vacated.any? { |seat| !plan.key?(seat) }

    plan
  end

  # 入れ替えながら決めると、同じ持ち場に入る休憩回しどうしのNGペア・資格者の人数が崩れることがあるので、
  # 決めたあとで確かめ直し、崩れる席は空ける(持ち場の人がいない席から先に空ける)
  def drop_conflicts(plan, base, vacated)
    loop do
      bad = plan.keys.sort_by { |seat| vacated.include?(seat) ? 1 : 0 }
        .find { |seat| !can_cover?(plan[seat], seat, base.merge(plan.except(seat))) }
      return plan unless bad

      plan.delete(bad)
    end
  end

  def cover_seat(seat, floaters, base, owner, seen)
    # 同じ持ち場に、ほかの休憩回しの人がすでに決まっていれば、その人も相手として見る
    around = base.merge(owner.invert.except(seat))
    candidates = floaters.select { |staff| can_cover?(staff, seat, around) }.sort_by { |staff| [ @visits[staff.id][seat.post.id], floaters.index(staff) ] }
    candidates.each do |staff|
      next if seen.include?(staff)

      seen << staff
      if !owner.key?(staff) || cover_seat(owner[staff], floaters, base, owner, seen)
        owner[staff] = seat
        return true
      end
    end
    false
  end

  # その席に入れるか(資格が要る席は、その持ち場に残る人で資格者が足りていなければ資格者だけ。
  # NGペアの相手がいる持ち場には入れない)
  def can_cover?(staff, seat, base)
    partners = base.select { |other_seat, _| other_seat.post.id == seat.post.id && other_seat != seat }.values
    return false if partners.any? { |other| @ng_pairs.include?([ staff.id, other.id ]) }

    requirement_for(seat.post).all? do |req|
      qualified?(staff, req) || partners.count { |other| qualified?(other, req) } >= req.required_count
    end
  end

  # 今までの生成と同じ向きで、時間が進むほど巡回順序を前へ進む。
  # 「配置場所は固定」では、その日ずっと同じ席
  def home_seat(staff, t)
    return @stay_seat[staff.id] if @stay

    group = @home_group[staff.id]
    return unless group

    seats = @seats_by_group[group]
    seats[(t - @regulars[group].index(staff)) % seats.size]
  end

  # 同じ休憩数・同じ連続勤務の人どうしは、時間ごとに順番をずらして休ませる
  def rest_order(staff, t) = (@people.index(staff) - t) % @people.size

  def requirement_for(post) = @requirements.fetch(post.id, [])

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
      @streak[staff.id] = 0
      @previous_seat.delete(staff.id)
    else
      @streak[staff.id] += 1
      @previous_seat[staff.id] = seat
      @visits[staff.id][post.id] += 1 if post
    end
    @slots_written[staff.id] << { group:, post:, slot_type:, start_time:, end_time: }
  end

  # 休憩のコマは、持ち場の人は自分の班に、休憩回しの人はその日いちばん多く入った班に書く
  def write_memberships
    members = Hash.new { |h, k| h[k] = [] }
    rows = []
    @slots_written.each do |staff_id, slots|
      staff = @people.find { |person| person.id == staff_id }
      busiest = slots.filter_map { |slot| slot[:group] }.tally.max_by(&:last)&.first
      rest_group = @home_group[staff_id] || busiest || @groups.first

      slots.each do |slot|
        group = slot[:group] || rest_group
        rows << { rotation_group: group, work_date: @date, staff:, post: slot[:post], start_time: slot[:start_time],
                  end_time: slot[:end_time], next_day: ShiftClock.next_day?(slot[:start_time]), slot_type: slot[:slot_type] }
        members[group] << staff.id
      end
    end
    # コマはまとめて書く(ScheduleSlot.insert_built!)
    ScheduleSlot.insert_built!(rows)
    @groups.each { |group| group.set_staffs_on!(@date, members[group].uniq) }
  end
end
