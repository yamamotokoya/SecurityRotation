# 自動配置画面の「自動で配置する」で、出勤者を本日必要な配置場所へ割り当てる。
#
# 配置場所の条件(Post の先頭)とスタッフの評価 S〜D(Staff の先頭)を守るように、1枠ずつ埋める。
# どの方針でも守ること(守れないときは警告を残す):
# - NGペアは同じ配置場所に入れない
# - 資格が必要な配置場所には、必要な人数の有資格者を入れる
# - 重要な配置場所に、評価 D(要注意人物)の人を入れない(入れられる人がいなければ空けておく)。
#   班で回す配置場所は、時間割で班の全員が班のすべての持ち場を回るので、重要な配置場所を
#   1つでも含む班は、班の配置場所すべてを重要として扱う(D 以外の人が足りないときだけ、
#   重要でない配置場所に D の人を入れ、警告を残す)。
#   ただし「配置場所は固定」の班(RotationGroup#stays_put?)は持ち場の人が動かないので、
#   配置場所ごとに見る(重要な配置場所だけに D の人を入れない。休憩回しの人は待機から出るので、
#   D の人を後回しにするのは RotationScheduleGenerator.distribute_relievers! で行う)
# - 「A以上(S・A)が◯人は必要」を先に満たす
# - 2人以上の配置場所を、C(新人)と D(要注意人物)だけ・その配置場所が初めての人だけで組ませない
# 条件を満たしたあと、残りの枠に誰を入れるかが方針ごとに違う(方針が効くのは重要でない配置場所だけ)。
# 重要な配置場所(班単位の扱いを含む)では、どの方針でも S → A → B → C の順に置く。同じ評価の人の中では、
# その配置場所の経験(ScoreBook#experience)が多い人を先に選ぶ。
# 「配置場所は固定」の班(まとまりは SharedReliefScheduler.stay_bundles)に資格が要る配置場所があるときは、
# 全部の配置場所を埋めたあと、その資格を持つ人を少なくとも1人、待機(休憩回し)に残す(keep_qualified_relievers!)。
# - 資格が複数あれば資格ごとに1人(1人で両方持っていれば1人でよい)。まとまりが分かれていれば、まとまりごとに残す
# - 待機に資格者がいなければ、そのまとまりの配置場所のうち、その資格が要らない席(または資格者が余っている席)に
#   入った資格者を、待機の人と入れ替える(そのまとまりで見つからなければ、ほかの「配置場所は固定」の班の席から)。入れ替えた人もその配置場所の条件(資格・NGペア・重要・A以上)を
#   満たすときだけ入れ替える(2人以上の配置場所を C・D だけ・初めての人だけの組にしないことも含む)。
#   持ち場の資格者が足りなくなる入れ替えはしない(持ち場を優先)
# - 残せなかったときは、時間割の知らせ(SharedReliefScheduler.stay_warnings)で知らせる
# - 「複数の配置場所を回る」班・単独・固定の配置場所の割り振りは変えない
# 選ぶたびに理由を記録し、自動配置画面で「なぜこの人がここに入ったか」を表示できるようにする。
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

  def initialize(posts:, staffs:, policy: DEFAULT_POLICY, date: Current.work_date)
    @posts = posts
    @staffs = staffs
    @policy = self.class.normalize_policy(policy)
    @date = date
    @score_book = ScoreBook.new(staffs, date)
    # 班(その日の回り方)ごとの重要な配置場所
    stay_codes = RotationGroup.multi_post.where(rotation_style: :stay, name: posts.filter_map { |post| post.cycle_code_on(date) }).pluck(:name)
    @key_by_post = posts.to_h do |post|
      [ post.id, stay_codes.include?(post.cycle_code_on(date)) ? [ "stay", post.id ] : RotationScheduleGenerator.group_key_for(post, date) ]
    end
    @important_by_key = posts.group_by { |post| @key_by_post[post.id] }.transform_values { |ps| ps.select(&:important?) }
    @ng_pairs = NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set
    @qualification_book = QualificationBook.new(staffs)
    @requirements = QualificationBook.requirements_by_post(posts.map(&:id))
  end

  def call
    @available = @staffs.dup
    @assignments = @posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
    @notes = {}

    posts = ordered_posts
    posts.each_with_index do |post, i|
      # このあとの配置場所が「A以上◯人」で必要とする人数(先に使い切らないように)
      @later_a_need = posts.drop(i + 1).sum { |p| p.min_a_count.to_i }
      fill_post(post)
    end
    keep_qualified_relievers!

    Result.new(assignments: @assignments, unassigned: @available, notes: @notes)
  end

  private

  # 「配置場所は固定」のまとまりごとの、その日の配置場所(コマの刻みがそろう班どうし)
  def stay_bundle_posts
    codes = @posts.filter_map { |post| post.cycle_code_on(@date) }.uniq
    groups = RotationGroup.multi_post.where(rotation_style: :stay, name: codes).to_a
    SharedReliefScheduler.stay_bundles(groups, @date).map do |bundle|
      names = bundle.map(&:name)
      @posts.select { |post| names.include?(post.cycle_code_on(@date)) }
    end
  end

  def keep_qualified_relievers!
    kept = {} # 残した人 => まとまりの番号(1人は1つのまとまりの休憩回しになる)
    bundles = stay_bundle_posts
    bundles.each_with_index do |posts, i|
      qualifications = posts.flat_map { |post| requirements_for(post) }.map(&:qualification).uniq
      qualifications.each do |qualification|
        holder = @available.find { |s| kept[s] == i && @qualification_book.qualified?(s, qualification.id) } ||
                 @available.find { |s| !kept.key?(s) && @qualification_book.qualified?(s, qualification.id) } ||
                 swap_out_qualified(posts + (bundles.flatten - posts), qualification, kept.keys)
        kept[holder] = i if holder
      end
    end
  end

  # 「配置場所は固定」の班の配置場所(posts の順に見る)に入った資格者を、待機の人と入れ替えて待機に残す。
  # 入れ替えた資格者を返す(できなければ nil)
  def swap_out_qualified(posts, qualification, kept)
    posts.each do |post|
      current = @assignments[post.id.to_s].map { |id| @staffs.find { |s| s.id == id } }
      current.select { |s| @qualification_book.qualified?(s, qualification.id) }.each do |holder|
        others = current - [ holder ]
        stand_in = (@available - kept).select { |s| can_replace?(post, others, holder, s) }
        next if stand_in.empty?

        chosen = lowest(stand_in, post)
        @assignments[post.id.to_s] = current.map { |s| s == holder ? chosen : s }.map(&:id)
        post_notes(post)["reasons"].delete(holder.id.to_s)
        note(post, chosen, [ "#{who(chosen)}を選択", "休憩回しに資格者（#{qualification.name}）を残すため" ])
        @available.delete(chosen)
        @available << holder
        return holder
      end
    end
    nil
  end

  # 入れ替えても、その配置場所の条件(資格者の人数・NGペア・重要・A以上の人数)が崩れないか
  def can_replace?(post, others, holder, stand_in)
    return false if ng_with_any?(stand_in, others)
    return false if guarded?(post) && @score_book.caution?(stand_in) && !@score_book.caution?(holder)

    before = others + [ holder ]
    after = others + [ stand_in ]
    # 入れ替える前より悪くなって、必要な人数を割るなら入れ替えない
    short = ->(need, &counted) { after.count(&counted) < [ need, before.count(&counted) ].min }
    return false if requirements_for(post).any? { |req| short.(req.required_count) { |s| @qualification_book.qualified?(s, req.qualification_id) } }
    return false if short.(post.min_a_count.to_i) { |s| a_or_above?(s) }
    # 2人以上の配置場所を、C・D だけ・その配置場所が初めての人だけの組にしない(fill_post と同じ)
    if after.size >= 2
      return false if after.all? { |s| c_or_d?(s) } && !before.all? { |s| c_or_d?(s) }
      return false if after.all? { |s| @score_book.first_time?(s, post) } && !before.all? { |s| @score_book.first_time?(s, post) }
    end

    true
  end

  def grade(staff) = @score_book.grade(staff)
  def rank(staff) = @score_book.rank(staff)
  def a_or_above?(staff) = @score_book.a_or_above?(staff)

  def requirements_for(post) = @requirements.fetch(post.id, [])

  # D(要注意人物)の人を入れない配置場所か(重要な配置場所と、それを含む班の配置場所)
  def guarded?(post) = @important_by_key.fetch(@key_by_post[post.id], []).any?

  # 条件のきつい配置場所から先に埋める(有資格者・A以上・D でない人が、
  # 条件のない配置場所に先に使われてしまわないように)。
  # 資格が必要 → A以上の人数が多い → 重要 → 重要な配置場所を含む班 → それ以外(登録の順)
  def ordered_posts
    @posts.each_with_index.sort_by do |post, i|
      [ requirements_for(post).empty? ? 1 : 0, -post.min_a_count.to_i, post.important? ? 0 : 1, guarded?(post) ? 0 : 1, i ]
    end.map(&:first)
  end

  def fill_post(post)
    req_count = post.required_count.to_i
    return if req_count <= 0 || @available.empty?

    current = []
    req_count.times do
      break if @available.empty?

      candidates = @available.reject { |s| ng_with_any?(s, current) }
      if candidates.empty?
        warn(post, "NGペアの組み合わせのため、これ以上配置できる人がいません")
        break
      end
      ng_note = "NGペアを避けて選択" if candidates.size < @available.size

      # 重要な配置場所(を含む班)には、D の人を入れない(これは方針に関係なく守る)
      excluded = []
      if guarded?(post)
        allowed = candidates.reject { |s| @score_book.caution?(s) }
        if allowed.empty? && post.important?
          warn(post, "重要な配置場所に入れられる人が足りません（D の人は自動では入れません）")
          break
        elsif allowed.empty?
          warn(post, "D の人しか残っていないため、重要な配置場所「#{important_names(post)}」のある班に入れました")
        else
          excluded = candidates - allowed
          candidates = allowed
        end
      end

      candidates, leads = narrow_candidates(post, current, candidates, req_count)
      candidates, keep_lead = keep_a_for_later(post, current, candidates)
      chosen, policy_lead = choose(post, current, candidates)
      policy_lead = keep_lead if keep_lead && leads.empty?
      # A以上でない人を選んだときは、D の人を外したことも書いておく(なぜ D の人ではないのか)
      caution_note = "D の人は外して選択" if excluded.any? && !a_or_above?(chosen)

      primary, *rest = leads.presence || [ policy_lead ]
      note(post, chosen, [ "#{primary}、#{who(chosen)}を選択", *rest, caution_note, ng_note ].compact)
      current << chosen
      @available.delete(chosen)
    end

    warn_unmet_conditions(post, current, req_count)
    # (有資格者が足りているかは、手動で動かした後も正しく出るよう、
    # 自動配置画面のポストカードがその場で数えて表示する)
    @assignments[post.id.to_s] = current.map(&:id)
  end

  # 方針に関係なく守りたい条件で、候補を絞り込む。絞り込むと誰も
  # 残らない場合は絞り込まずに選ぶ(警告は warn_unmet_conditions で残す)。
  # 戻り値: [候補, 絞り込んだ理由(「〜ため」「〜よう」)の配列]
  def narrow_candidates(post, current, candidates, req_count)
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
      leads << "資格者（#{req.qualification.name}）が必要なため"
    end

    # A以上の必要人数を、先に満たす
    if current.count { |s| a_or_above?(s) } < post.min_a_count.to_i
      a_people = candidates.select { |s| a_or_above?(s) }
      if a_people.any?
        candidates = a_people
        leads << "A以上が#{post.min_a_count}人必要なため"
      end
    end

    # 2人以上の配置場所の最後の1枠。それまでの全員が C(新人)か D(要注意人物)なら、B以上の人を選ぶ
    last_slot = req_count >= 2 && remaining == 1
    if last_slot && current.all? { |s| c_or_d?(s) }
      b_or_above = candidates.reject { |s| c_or_d?(s) }
      if b_or_above.any?
        candidates = b_or_above
        leads << "C・D だけにならないよう"
      end
    end

    # それまでの全員が、この配置場所が初めてなら、経験者を選ぶ
    if last_slot && current.all? { |s| @score_book.first_time?(s, post) }
      experienced = candidates.reject { |s| @score_book.first_time?(s, post) }
      if experienced.any?
        candidates = experienced
        leads << "この配置場所が初めての人だけにならないよう"
      elsif candidates.all? { |s| @score_book.first_time?(s, post) }
        warn(post, "この配置場所の経験者がいないため、初めての人だけの組み合わせです")
      end
    end

    [ candidates, leads ]
  end

  # この配置場所の「A以上◯人」を満たしたあと、残っている A以上の人がこのあとの配置場所の
  # 「A以上◯人」でちょうど要る人数しかいなければ、ここには A以上でない人を入れる
  def keep_a_for_later(post, current, candidates)
    return [ candidates, nil ] if current.count { |s| a_or_above?(s) } < post.min_a_count.to_i
    return [ candidates, nil ] if @later_a_need.zero? || @available.count { |s| a_or_above?(s) } > @later_a_need

    others = candidates.reject { |s| a_or_above?(s) }
    others.any? ? [ others, "A以上をほかの配置場所に残すため" ] : [ candidates, nil ]
  end

  # 方針ごとの選び方。戻り値: [選んだ人, 理由(「〜ため」)]
  # 重要な配置場所(班単位の扱いを含む)は、どの方針でも S → A → B → C の順に置く
  def choose(post, current, candidates)
    if guarded?(post)
      entrust(candidates, post)
    elsif @policy == "balanced_pair" && current.size.odd?
      c_people = candidates.select { |s| grade(s).c? }
      [ lowest(c_people.presence || candidates, post), current.any? { |s| a_or_above?(s) } ? "A以上と組ませるため" : "組の相手として" ]
    elsif @policy == "balanced_pair"
      [ highest(candidates, post), "組の軸として" ]
    else
      reserve(candidates, post)
    end
  end

  # 重要な配置場所(を含む班)には、S → A → B → C の順に置く
  def entrust(candidates, post)
    chosen = highest(candidates, post)
    lead =
      if candidates.size == 1 then "ほかに入れる人がいないため"
      elsif a_or_above?(chosen) then "重要な配置場所のため"
      elsif grade(chosen).c? then "B以上の人が残っていないため"
      else "A以上の人が残っていないため"
      end
    [ chosen, lead ]
  end

  # 条件を満たしたあとは、評価の低い人から入れて S・A を残しておく(ほかの配置場所や休憩回しに使う)
  def reserve(candidates, post)
    chosen = lowest(candidates, post)
    if candidates.size == 1
      [ chosen, "ほかに入れる人がいないため" ]
    elsif !a_or_above?(chosen) && candidates.any? { |s| a_or_above?(s) }
      [ chosen, "S・A を温存するため" ]
    else
      [ chosen, "条件を満たしているため" ]
    end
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
