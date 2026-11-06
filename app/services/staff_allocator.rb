# 自動配置画面の「⚡ 実行」で、出勤者を本日必要なポストへ割り当てる。
# (以前は RotationsController の allocate_* メソッドだった処理)
#
# 4つの方針は「ポストを処理する順番」と「候補から1人を選ぶ基準」だけが
# 違い、1枠ずつ埋めていく流れは共通。選ぶたびに理由を記録し、自動配置画面で
# 「なぜこの人がここに入ったか」を表示できるようにする。
#
# 戻り値の notes は { "ポストID" => { "reasons" => { "スタッフID" => [理由, ...] },
#                                    "warnings" => [警告, ...] } }
class StaffAllocator
  POLICIES = %w[target_just balanced_pair reserve_veteran reserve_rookie].freeze

  Result = Struct.new(:assignments, :unassigned, :notes, keyword_init: true)

  def initialize(posts:, staffs:, policy: "target_just", date: Current.work_date)
    @posts = posts
    @staffs = staffs
    @policy = POLICIES.include?(policy) ? policy : "target_just"
    @score_book = ScoreBook.new(staffs, date)
    @ng_pairs = NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set
    @qualification_book = QualificationBook.new(staffs)
    @requirements = QualificationBook.requirements_by_post(posts.map(&:id))
  end

  def call
    @available = @staffs.dup
    @assignments = @posts.each_with_object({}) { |p, h| h[p.id.to_s] = [] }
    @notes = {}

    ordered_posts.each { |post| fill_post(post) }

    Result.new(assignments: @assignments, unassigned: @available, notes: @notes)
  end

  private

  def score(staff) = @score_book.score(staff)

  def requirements_for(post) = @requirements.fetch(post.id, [])

  # ★ 追加: 資格が必要なポストを先に処理する(有資格者が他のポストに
  # 先に使われてしまわないように)。それ以外の順番は各方針のまま
  def ordered_posts
    policy_order.each_with_index.sort_by { |post, i| [ requirements_for(post).empty? ? 1 : 0, i ] }.map(&:first)
  end

  def policy_order
    case @policy
    when "target_just"
      @posts.sort_by { |p| - ((p.min_score || 0).to_f / [ p.required_count.to_i, 1 ].max) }
    when "reserve_rookie"
      @posts.sort_by { |p| - (p.min_score || 0) }
    else
      @posts
    end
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

      candidates, narrow_notes = narrow_candidates(post, current, candidates, req_count)
      chosen, reason = choose(post, current, candidates, req_count)

      note(post, chosen, [ reason, *narrow_notes, ng_note ].compact)
      current << chosen
      @available.delete(chosen)
    end

    # (有資格者が足りているかは、手動で動かした後も正しく出るよう、
    # 自動配置画面のポストカードがその場で数えて表示する)
    @assignments[post.id.to_s] = current.map(&:id)
  end

  # 方針に関係なく守りたい条件で、候補を絞り込む。絞り込むと誰も
  # 残らない場合は絞り込まずに選び、警告を残す。
  # 戻り値: [候補, 絞り込んだ理由の配列]
  def narrow_candidates(post, current, candidates, req_count)
    remaining = req_count - current.size
    notes = []

    # 必要な有資格者の人数を満たす(残りの枠が、まだ足りない有資格者の
    # 人数と同じになったら、有資格者だけから選ぶ)
    requirements_for(post).each do |req|
      short = req.required_count - current.count { |s| @qualification_book.qualified?(s, req.qualification_id) }
      next if short <= 0 || remaining > short

      qualified = candidates.select { |s| @qualification_book.qualified?(s, req.qualification_id) }
      next if qualified.empty?

      candidates = qualified
      notes << "資格者（#{req.qualification.name}）が必要なため選択"
    end

    # 2人以上のポストを、そのポストが初めての人だけで組ませない
    # (最後の1枠で、それまでの全員が初めてなら経験者を選ぶ)
    if req_count >= 2 && remaining == 1 && current.all? { |s| @score_book.first_time?(s, post) }
      experienced = candidates.reject { |s| @score_book.first_time?(s, post) }
      if experienced.any?
        return [ experienced, notes << "初めての人だけにならないよう経験者を選択" ]
      elsif candidates.all? { |s| @score_book.first_time?(s, post) }
        warn(post, "この配置場所の経験者がいないため、初めての人だけの組み合わせです")
      end
    end

    [ candidates, notes ]
  end

  # 方針ごとの選び方。戻り値: [選んだ人, 理由]
  def choose(post, current, candidates, req_count)
    case @policy
    when "target_just"
      target_score = post.min_score || 0
      needed = target_score - current.sum { |s| score(s) }
      if needed > 0
        ideal = needed.to_f / (req_count - current.size)
        suitable = candidates.select { |s| score(s) >= ideal }
        if (chosen = suitable.min_by { |s| score(s) })
          [ chosen, "目標スコアまで残り#{needed}点のため、足りる中で最もスコアの低い人を選択" ]
        else
          [ candidates.max_by { |s| score(s) }, "目標スコアに近づけるため、最もスコアの高い人を選択" ]
        end
      else
        [ candidates.min_by { |s| score(s) }, "目標スコアに届いているため、ベテランを温存してスコアの低い人を選択" ]
      end
    when "balanced_pair"
      if current.size.even?
        [ candidates.max_by { |s| score(s) }, "ペアの軸として、スコアの高い人を選択" ]
      else
        [ candidates.min_by { |s| score(s) }, "スコアの高い人と組ませるため、スコアの低い人を選択" ]
      end
    when "reserve_veteran"
      [ candidates.min_by { |s| score(s) }, "ベテランを温存するため、スコアの低い人から選択" ]
    when "reserve_rookie"
      [ candidates.max_by { |s| score(s) }, "目標スコアの高い配置場所へ、スコアの高い人を集中" ]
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
