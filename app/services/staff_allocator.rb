# 配置の画面の「自動で配置する」で、出勤者を本日必要な配置場所へ割り当てる。
#
# 配置場所の条件(Post の先頭)とスタッフの評価 S〜D(Staff の先頭)を守るように、1枠ずつ埋める。
# どの方針でも守ること(守れないときは警告を残す):
# - NGペアは同じ配置場所に入れない。休憩回しが「ローテーションごと」の現場(Site#shared_relief? が切。Site の先頭)では、
#   同じローテーション(同じ rotation_group_code の配置場所すべて)にも入れない(作り手の決め 2026-12-01)。
#   ローテーションの全員が交代でローテーションのすべての配置場所を回り、休憩もローテーションの中で回すので、
#   同じローテーションにいれば一緒に組む時間が出るため。どうしても入れる人がいなければ、配置場所の中だけ見て入れ、
#   警告「NGペアの◯◯さんと◯◯さんが同じローテーション「◯◯」に入っています」を残す。
#   休憩回しが「全体で回す」現場では、時間割で同じ時間に同じ配置場所にしないので、配置場所の中だけ見る。
#   交代ありの配置・交代なしの配置はローテーションではないので、配置場所の中だけ見る
# - 資格が必要な配置場所には、必要な人数の有資格者を入れる
# - 重要な配置場所に、評価 D(要注意人物)の人を入れない(入れられる人がいなければ空けておく)。
#   班で回す配置場所は、時間割で班の全員が班のすべての持ち場を回るので、重要な配置場所を
#   1つでも含む班は、班の配置場所すべてを重要として扱う(D 以外の人が足りないときだけ、
#   重要でない配置場所に D の人を入れ、警告を残す)。
# - 「A以上(S・A)が◯人は必要」を先に満たす
# - 2人以上の配置場所を、C(新人)と D(要注意人物)だけ・その配置場所が初めての人だけで組ませない
# 条件を満たしたあと、残りの枠に誰を入れるかが方針ごとに違う(方針が効くのは重要でない配置場所だけ)。
# 重要な配置場所(班単位の扱いを含む)では、どの方針でも S → A → B → C の順に置く。同じ評価の人の中では、
# その配置場所の経験(ScoreBook#experience)が多い人を先に選ぶ。
# 選ぶたびに理由を記録し、配置の画面で「なぜこの人がここに入ったか」を表示できるようにする。
# 理由の1行目は、その人に決まった本当の決め手を「〜ため(なので・よう)、C の佐藤さんを選択」の形で書く
# (目安40字前後)。決め手は次の順に見る:
# - NGペア・D の人を外したことで選ぶ人が変わったとき → 「鈴木さんと NGペアの田中さんを避け、…」
#   (同じローテーションの別の配置場所にいる人との NGペアなら「同じローテーションの鈴木さんと NGペアの田中さんを避け、…」)
# - 方針に関係なく守る条件で絞ったとき(資格・A以上の人数・C・D だけにしない・初めての人だけにしない)
#   → 「この配置場所に必要な資格（普通救命講習）を持つ…」「2人の配置場所が C・D だけにならないよう、…」
# - あとの配置場所の「A以上◯人」に A以上を残したとき → 「A以上を「正門」に残すため、…」
# - それ以外は方針の選び方(重要な配置場所は評価の高い順、重要でない配置場所は C から入れて
#   B以上を残す、組ませる方針は A以上の人と C を組ませる)
# 2行目からは、ほかに効いた条件と、同じ評価の人の中で経験の多さで決めたときの経験日数。
# 同じ配置場所・同じ出勤・同じ方針なら、何度配置しても同じ人が同じ所に入り、同じ理由になる
# (渡された順に左右されないよう、配置場所もスタッフも登録の順(ID)に並べ直してから選ぶ。乱数・時刻は使わない)。
#
# ■ 必要な時間のある配置場所(Post の先頭の「必要な時間」。作り手の決め 2026-12-01)
# 人数は時間で数える。どのローテーションにも組み込まない配置場所(Post#open_on?)には専用の人を入れない(その時間に
# 休憩中の人が入る。OpenPostFiller)。ただし、その日に休憩中の人を出せる配置場所(ローテーション・一日中の交代ありの配置)が
# 無い日は、一日中の交代ありの配置と同じに名札を付ける(その人たちで交代する。作り手の決め 2026-12-11)。
# 必要な時間が1コマ以内の配置場所(Post#short_on?)は、交代なしの配置でも名札を付けない(休憩中の人が入る。Post の先頭の (D))。
# ローテーションの中の特定時間の配置(Post#spot?。必要な時間がローテーションの始業〜終業の50%以下。作り手の決め 2026-12-01 の3回目)
# にも名札(専用の人)を付けない。本番で、ビバリウム閉館(16:00〜16:30)に名札が付いた人が、一日中その配置場所の人に見えていた。
# その分の人は、ローテーションの休憩回し(余った人・待機)になる: ローテーションに入る人数(同時に要る人数・延べの人数。
# RotationScheduleGenerator.build_cluster_data)は特定時間の配置の分も数えたままなので、名札の付かない分は待機から足され
# (休憩回しが「全体で回す」日は、特定のローテーションに足さず、全体の休憩回しになる)、
# 時間割では、そのコマに休んでいる人が特定時間の配置に入る(SharedReliefScheduler の「1つの班だけで回す」)。
# 通常の配置には、ローテーションの同時に要る人数までだけ入れる(一日中の配置場所から、そのあとは必要な時間の早い順)。
# 一日中の配置場所だけなら、今までと同じ人数・同じ順に入れる。
#
# 戻り値の notes は { "ポストID" => { "reasons" => { "スタッフID" => [理由, ...] },
#                                    "warnings" => [警告, ...] } }
class StaffAllocator
  POLICIES = {
    "standard" => "標準（条件を守る）",
    "balanced_pair" => "A以上と C を組ませる"
  }.freeze
  DEFAULT_POLICY = "standard".freeze
  # 以前の方針(目標スコアの仕組み)の名前。保存してある日の方針は、近いものに読み替える
  LEGACY_POLICIES = {
    "target_just" => "standard",
    "reserve_veteran" => "standard",
    "reserve_rookie" => "standard",
    "important_first" => "standard"
  }.freeze

  Result = Struct.new(:assignments, :unassigned, :notes, keyword_init: true)

  def self.normalize_policy(policy)
    policy = LEGACY_POLICIES.fetch(policy.to_s, policy.to_s)
    POLICIES.key?(policy) ? policy : DEFAULT_POLICY
  end

  # NGペアが同じローテーションに入ったときの知らせ(自動配置・休憩回し・配置の画面の「気をつけること」で同じ文にする。
  # 2人は登録の順に並べる)
  def self.ng_in_rotation_warning(a, b, rotation_name)
    first, second = [ a, b ].sort_by(&:id)
    "NGペアの#{first.name}さんと#{second.name}さんが同じローテーション「#{rotation_name}」に入っています"
  end

  def initialize(posts:, staffs:, policy: DEFAULT_POLICY, date: Current.work_date)
    # 渡された順(SQL の並びなど)で結果が変わらないよう、登録の順(ID)にそろえてから選ぶ
    @posts = posts.sort_by(&:id)
    @staffs = staffs.sort_by(&:id)
    @policy = self.class.normalize_policy(policy)
    @date = date
    @score_book = ScoreBook.new(@staffs, date)
    # 班(その日の回り方)ごとの重要な配置場所
    @key_by_post = @posts.to_h { |post| [ post.id, RotationScheduleGenerator.group_key_for(post, date) ] }
    @important_by_key = @posts.group_by { |post| @key_by_post[post.id] }.transform_values { |ps| ps.select(&:important?) }
    @ng_pairs = NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set
    # NGペアを同じローテーションにも入れない現場か(休憩回しが「ローテーションごと」。先頭)
    @ng_apart_in_rotation = @ng_pairs.any? && !(@posts.first&.site || Current.site || Site.new).shared_relief?
    @qualification_book = QualificationBook.new(@staffs)
    @requirements = QualificationBook.requirements_by_post(@posts.map(&:id))
    # ローテーションごとの同時に要る人数(先頭の「必要な時間」)。ここまでしか、そのローテーションの配置場所へ入れない
    @posts_by_key = @posts.group_by { |post| @key_by_post[post.id] }
    @peak_by_key = @posts_by_key.to_h do |key, ps|
      from, to = RotationScheduleGenerator.cluster_span(key, ps, @date)
      [ key, Post.peak_need(ps, from, to) ]
    end
    # 名札を付けない配置場所(どこにも組み込まない必要な時間のある配置場所と、ローテーションの中の特定時間の配置)
    sources = Post.open_sources(date, @posts)
    @no_tag_ids = @posts.select { |post| post.open_on?(date, sources:) || post.spot?(date) }.map(&:id).to_set
  end

  def call
    @available = @staffs.dup
    @assignments = @posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
    @notes = {}

    posts = ordered_posts
    posts.each_with_index do |post, i|
      # このあとの配置場所が「A以上◯人」で必要とする人数(先に使い切らないように)
      @later_a_posts = posts.drop(i + 1).select { |p| p.min_a_count.to_i.positive? }
      @later_a_need = @later_a_posts.sum { |p| p.min_a_count.to_i }
      fill_post(post)
    end

    Result.new(assignments: @assignments, unassigned: @available, notes: @notes)
  end

  private

  def grade(staff) = @score_book.grade(staff)
  def rank(staff) = @score_book.rank(staff)
  def a_or_above?(staff) = @score_book.a_or_above?(staff)

  def requirements_for(post) = @requirements.fetch(post.id, [])

  # D(要注意人物)の人を入れない配置場所か(重要な配置場所と、それを含む班の配置場所)
  def guarded?(post) = @important_by_key.fetch(@key_by_post[post.id], []).any?

  # 条件のきつい配置場所から先に埋める(有資格者・A以上・D でない人が、
  # 条件のない配置場所に先に使われてしまわないように)。
  # 資格が必要 → A以上の人数が多い → 重要 → 重要な配置場所を含む班 → それ以外(登録の順)
  # 一日中の配置場所を先に、必要な時間のある配置場所はそのあとに時間の早い順(ローテーションの同時に要る人数まで入れるので、
  # 一日中いる配置場所と、朝から要る配置場所を先に埋める。一日中の配置場所だけなら並びは今までと同じ)
  def ordered_posts
    @posts.each_with_index.sort_by do |post, i|
      [ post.all_day? ? 0 : 1, post.need_start_minute.to_i,
        requirements_for(post).empty? ? 1 : 0, -post.min_a_count.to_i, post.important? ? 0 : 1, guarded?(post) ? 0 : 1, i ]
    end.map(&:first)
  end

  # この配置場所に入れる人数。必要な時間のある配置場所は、時間で数える(先頭の「必要な時間」):
  # - どのローテーションにも組み込まない配置場所(Post#open_on?)には、専用の人を入れない(休憩中の人が入る。OpenPostFiller)
  # - ローテーションの中の特定時間の配置(Post#spot?)にも入れない(その分の人はローテーションの休憩回しになる。先頭)
  # - 通常の配置は、そのローテーションの同時に要る人数を超えない分だけ(残りはローテーションの人が交代で入る)
  def seats_for(post)
    return 0 if @no_tag_ids.include?(post.id)

    key = @key_by_post[post.id]
    room = @peak_by_key.fetch(key, 0) - @posts_by_key.fetch(key, []).sum { |p| @assignments[p.id.to_s].size }
    [ post.required_count.to_i, room ].min
  end

  def fill_post(post)
    req_count = seats_for(post)
    return if req_count <= 0 || @available.empty?

    current = []
    req_count.times do
      break if @available.empty?

      candidates = @available.reject { |s| ng_with_any?(s, current) }
      if candidates.empty?
        warn(post, "NGペアの組み合わせのため、これ以上配置できる人がいません")
        break
      end
      # 同じローテーションの別の配置場所にいる人とも NGペアにしない(ローテーションごとの現場。先頭)。
      # 外すと誰も残らなければ、配置場所の中だけ見て入れる(選んだあとで警告を残す)
      mates = rotation_mates(post)
      apart = candidates.reject { |s| ng_with_any?(s, mates) }
      candidates = apart if apart.any?
      ng_excluded = @available - candidates

      # 重要な配置場所(を含む班)には、D の人を入れない(これは方針に関係なく守る)
      d_excluded = []
      if guarded?(post)
        allowed = candidates.reject { |s| @score_book.caution?(s) }
        if allowed.empty? && post.important?
          warn(post, "重要な配置場所に入れられる人が足りません（D の人は自動では入れません）")
          break
        elsif allowed.empty?
          warn(post, "D の人しか残っていないため、重要な配置場所「#{important_names(post)}」のあるローテーションに入れました")
        else
          d_excluded = candidates - allowed
          candidates = allowed
        end
      end

      chosen, lines = pick(post, current, candidates, req_count, d_excluded:)
      # NGペア・D の人を外したことが決め手なら、それを1行目にする(2行目以降のほかに効いた条件・経験日数は残す)
      if (excluded_line = excluded_lines(post, current, req_count, chosen, ng_excluded, d_excluded))
        lines = [ *excluded_line, *lines.drop(1) ]
      end

      note(post, chosen, lines)
      warn_ng_in_rotation(post, chosen, mates)
      current << chosen
      @available.delete(chosen)
    end

    warn_unmet_conditions(post, current, req_count)
    # (有資格者が足りているかは、手動で動かした後も正しく出るよう、
    # 配置の画面のポストカードがその場で数えて表示する)
    @assignments[post.id.to_s] = current.map(&:id)
  end

  # 候補から1人を選び、[選んだ人, 理由の行の配列] を返す。quiet のときは警告を残さない
  # (NGペア・D の人を外さなかったら誰になったかを試すときに使う)
  def pick(post, current, candidates, req_count, d_excluded: [], quiet: false)
    candidates, leads = narrow_candidates(post, current, candidates, req_count, quiet:)
    candidates, keep_lead = keep_a_for_later(post, current, candidates)
    chosen, policy_line = choose(post, current, candidates, d_excluded:)

    lines =
      if leads.any? then [ leads.first.first.(chosen), *leads.drop(1).map(&:last) ]
      elsif keep_lead then [ keep_lead.(chosen) ]
      else [ policy_line ]
      end
    [ chosen, [ *lines, experience_note(post, chosen, candidates) ].compact ]
  end

  # NGペア・D の人を外したことで、選ぶ人が変わったときの理由(変わらなければ nil)
  def excluded_lines(post, current, req_count, chosen, ng_excluded, d_excluded)
    return if ng_excluded.empty? && d_excluded.empty?

    pool = @available
    pool = pool.reject { |s| @score_book.caution?(s) } if d_excluded.empty? && guarded?(post) && pool.any? { |s| !@score_book.caution?(s) }
    would, = pick(post, current, pool, req_count, quiet: true)
    return if would == chosen

    if ng_excluded.include?(would)
      if (partner = current.find { |s| ng_with_any?(would, [ s ]) })
        [ "#{partner.name}さんと NGペアの#{would.name}さんを避け、#{who(chosen)}を選択" ]
      else
        partner = rotation_mates(post).find { |s| ng_with_any?(would, [ s ]) }
        [ "同じローテーションの#{partner.name}さんと NGペアの#{would.name}さんを避け、#{who(chosen)}を選択" ]
      end
    elsif d_excluded.include?(would)
      [ "#{guarded_place(post)}に D の人は入れないため、#{who(chosen)}を選択" ]
    end
  end

  # 同じ評価の人の中で、この配置場所の経験の多さで決めたときの一言
  def experience_note(post, chosen, candidates)
    days = @score_book.experience(chosen, post)
    peers = candidates.select { |s| s != chosen && grade(s).letter == grade(chosen).letter }
    return if days.zero? || peers.empty? || peers.any? { |s| @score_book.experience(s, post) >= days }

    "同じ #{grade(chosen).letter} の中で、ここの経験が多い（#{days}日）"
  end

  # 方針に関係なく守りたい条件で、候補を絞り込む。絞り込むと誰も
  # 残らない場合は絞り込まずに選ぶ(警告は warn_unmet_conditions で残す)。
  # 戻り値: [候補, 絞り込んだ理由の配列]。理由は [選んだ人から1行目を作る式, 2行目以降に書く短い文]
  def narrow_candidates(post, current, candidates, req_count, quiet: false)
    remaining = req_count - current.size
    leads = []

    # 必要な有資格者の人数を満たす(残りの枠が、まだ足りない有資格者の
    # 人数と同じになったら、有資格者だけから選ぶ)
    requirements_for(post).each do |req|
      short = req.required_count - current.count { |s| @qualification_book.qualified?(s, req.qualification_id) }
      next if short <= 0 || remaining > short

      qualified = candidates.select { |s| @qualification_book.qualified?(s, req.qualification_id) }
      next if qualified.empty?

      candidates = qualified
      name = req.qualification.name
      leads << [ ->(c) { "この配置場所に必要な資格（#{name}）を持つ #{who(c)}を選択" }, "資格者（#{name}）が必要なため" ]
    end

    # A以上の必要人数を、先に満たす
    if current.count { |s| a_or_above?(s) } < post.min_a_count.to_i
      a_people = candidates.select { |s| a_or_above?(s) }
      if a_people.any?
        candidates = a_people
        need = post.min_a_count
        leads << [ ->(c) { "A以上が#{need}人要る配置場所なので、#{who(c)}を選択" }, "A以上が#{need}人必要なため" ]
      end
    end

    # 2人以上の配置場所の最後の1枠。それまでの全員が C(新人)か D(要注意人物)なら、B以上の人を選ぶ
    last_slot = req_count >= 2 && remaining == 1
    if last_slot && current.all? { |s| c_or_d?(s) }
      b_or_above = candidates.reject { |s| c_or_d?(s) }
      if b_or_above.any?
        candidates = b_or_above
        leads << [ ->(c) { "#{req_count}人の配置場所が C・D だけにならないよう、#{who(c)}を選択" }, "C・D だけにならないよう" ]
      end
    end

    # それまでの全員が、この配置場所が初めてなら、経験者を選ぶ
    if last_slot && current.all? { |s| @score_book.first_time?(s, post) }
      experienced = candidates.reject { |s| @score_book.first_time?(s, post) }
      if experienced.any?
        candidates = experienced
        leads << [ ->(c) { "初めての人だけにならないよう、ここを#{@score_book.experience(c, post)}日経験した #{who(c)}を選択" },
                   "この配置場所が初めての人だけにならないよう" ]
      elsif !quiet && candidates.all? { |s| @score_book.first_time?(s, post) }
        warn(post, "この配置場所の経験者がいないため、初めての人だけの組み合わせです")
      end
    end

    [ candidates, leads ]
  end

  # この配置場所の「A以上◯人」を満たしたあと、残っている A以上の人がこのあとの配置場所の
  # 「A以上◯人」でちょうど要る人数しかいなければ、ここには A以上でない人を入れる。
  # 戻り値: [候補, 選んだ人から理由を作る式(残さなかったときは nil)]
  def keep_a_for_later(post, current, candidates)
    return [ candidates, nil ] if current.count { |s| a_or_above?(s) } < post.min_a_count.to_i
    return [ candidates, nil ] if @later_a_need.zero? || @available.count { |s| a_or_above?(s) } > @later_a_need

    others = candidates.reject { |s| a_or_above?(s) }
    return [ candidates, nil ] if others.empty?

    names = @later_a_posts.map(&:name)
    places = "「#{names.first(2).join("」「")}」#{"など" if names.size > 2}"
    [ others, ->(c) { "A以上を#{places}に残すため、#{who(c)}を選択" } ]
  end

  # 方針ごとの選び方。戻り値: [選んだ人, 理由の1行目]
  # 重要な配置場所(班単位の扱いを含む)は、どの方針でも S → A → B → C の順に置く
  def choose(post, current, candidates, d_excluded: [])
    if guarded?(post)
      entrust(candidates, post, d_excluded)
    elsif @policy == "balanced_pair" && current.size.odd?
      pair_with(current.last, candidates, post)
    elsif @policy == "balanced_pair"
      chosen = highest(candidates, post)
      [ chosen, candidates.size == 1 ? "ほかに入れる人がいないため、#{who(chosen)}を選択" : "C と組む軸として、評価の高い順に #{who(chosen)}を選択" ]
    else
      reserve(candidates, post)
    end
  end

  # 組ませる方針の2人目。1人目(partner)の相手に C の人を選ぶ
  def pair_with(partner, candidates, post)
    c_people = candidates.select { |s| grade(s).c? }
    chosen = lowest(c_people.presence || candidates, post)
    line =
      if candidates.size == 1 then "ほかに入れる人がいないため、#{who(chosen)}を選択"
      elsif c_people.empty? then "C の人が残っていないため、組の相手に #{who(chosen)}を選択"
      elsif a_or_above?(partner) then "#{who(partner)}と組ませるため、#{who(chosen)}を選択"
      # 1人目が A以上でないのは、本当に A以上が残っていないときだけそう書く
      # (資格などの条件で1人目の候補が絞られただけなら、A以上はまだ待機にいる)
      elsif @available.none? { |s| a_or_above?(s) } then "A以上が残っていないため、#{who(partner)}と組む #{who(chosen)}を選択"
      else "組ませる方針なので、#{who(partner)}の相手に #{who(chosen)}を選択"
      end
    [ chosen, line ]
  end

  # 重要な配置場所(を含む班)には、S → A → B → C の順に置く
  def entrust(candidates, post, d_excluded = [])
    chosen = highest(candidates, post)
    line =
      if candidates.size == 1 && d_excluded.any? then "#{guarded_place(post)}に D の人は入れないため、#{who(chosen)}を選択"
      elsif candidates.size == 1 then "ほかに入れる人がいないため、#{who(chosen)}を選択"
      elsif grade(chosen).d? then "D の人しか残っていないため、#{who(chosen)}を選択"
      elsif a_or_above?(chosen) && post.important? then "重要な配置場所なので、評価の高い順に #{who(chosen)}を選択"
      elsif a_or_above?(chosen) then "ローテーションで重要な「#{important_names(post)}」も回るので、評価の高い順に #{who(chosen)}を選択"
      elsif grade(chosen).c? then "B以上の人が残っていないため、#{who(chosen)}を選択"
      else "A以上の人が残っていないため、#{who(chosen)}を選択"
      end
    [ chosen, line ]
  end

  # 「重要な配置場所」/「重要な配置場所のある班」
  def guarded_place(post) = post.important? ? "重要な配置場所" : "重要な配置場所のあるローテーション"

  # 条件を満たしたあとは、評価の低い人から入れて S・A を残しておく(ほかの配置場所や休憩回しに使う)。
  # C(新人)を先に入れて経験を積ませ、D はその次。理由には、ほかに残した評価も書く
  def reserve(candidates, post)
    chosen = lowest(candidates, post)
    return [ chosen, "ほかに入れる人がいないため、#{who(chosen)}を選択" ] if candidates.size == 1

    order = RESERVE_ORDER.fetch(grade(chosen).letter)
    kept = candidates.map { |s| grade(s).letter }.select { |l| l != "D" && RESERVE_ORDER.fetch(l) > order }
    kept_label = if kept.include?("B") then "B以上"
    elsif kept.include?("A") then "A以上"
    elsif kept.include?("S") then "S"
    end
    head = grade(chosen).c? ? "経験を積めるよう " : (grade(chosen).d? ? "" : "評価の低い順に ")
    [ chosen, "重要でない配置場所なので、#{head}#{who(chosen)}を選択#{"（#{kept_label}はほかに残す）" if kept_label}" ]
  end

  def entrust_key(staff, post)
    [ -rank(staff), -@score_book.experience(staff, post), -grade(staff).days, staff.id ]
  end

  def important_names(post) = @important_by_key.fetch(@key_by_post[post.id], []).map(&:name).join("」「")

  # 重要でない配置場所で先に入れる順。C(新人)を先に入れて経験を積ませ、D(要注意人物)はその次。
  # B 以上を残すのは、重要な配置場所や休憩回しに回すため。同じ評価の中では、この配置場所の経験が多い人から
  RESERVE_ORDER = { "C" => 0, "D" => 1, "B" => 2, "A" => 3, "S" => 4 }.freeze
  def lowest(candidates, post)
    candidates.min_by { |s| [ RESERVE_ORDER.fetch(grade(s).letter), -@score_book.experience(s, post), s.id ] }
  end

  def c_or_d?(staff) = grade(staff).c? || grade(staff).d?

  def highest(candidates, post)
    candidates.min_by { |s| entrust_key(s, post) }
  end

  # 「A の鈴木さん」
  def who(staff) = "#{grade(staff).letter} の#{staff.name}さん"

  def warn_unmet_conditions(post, current, req_count)
    need = post.min_a_count.to_i
    have = current.count { |s| a_or_above?(s) }
    warn(post, "A以上が足りません（必要 #{need}人・今 #{have}人）") if have < need

    if req_count >= 2 && current.size >= 2 && current.all? { |s| c_or_d?(s) }
      warn(post, "B以上の人が残っていないため、C・D だけの組み合わせです")
    end
  end

  # その配置場所と同じローテーションの、ほかの配置場所にもう入った人(NGペアを同じローテーションに入れない現場だけ。先頭)。
  # 交代ありの配置・交代なしの配置・単独で使う日の配置場所はローテーションではないので空
  def rotation_mates(post)
    return [] unless @ng_apart_in_rotation

    key = @key_by_post[post.id]
    return [] unless RotationScheduleGenerator.rotation_key?(key)

    ids = @posts_by_key.fetch(key, []).reject { |p| p.id == post.id }.flat_map { |p| @assignments[p.id.to_s] }
    @staffs.select { |s| ids.include?(s.id) }
  end

  # どうしても入れる人がいなくて、同じローテーションに NGペアの相手がいる人を入れたときの警告
  def warn_ng_in_rotation(post, chosen, mates)
    mates.select { |s| ng_with_any?(chosen, [ s ]) }.each do |partner|
      warn(post, self.class.ng_in_rotation_warning(partner, chosen, @key_by_post[post.id].last))
    end
  end

  def ng_with_any?(staff, others)
    others.any? { |o| @ng_pairs.include?([ staff.id, o.id ]) }
  end

  def post_notes(post)
    @notes[post.id.to_s] ||= { "reasons" => {}, "warnings" => [] }
  end

  def note(post, staff, reasons)
    post_notes(post)["reasons"][staff.id.to_s] = reasons
  end

  def warn(post, message)
    warnings = post_notes(post)["warnings"]
    warnings << message unless warnings.include?(message)
  end
end
