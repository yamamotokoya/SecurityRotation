# 時間割の画面の「経験者がいるか」の知らせ(RotationGroupsHelper#group_caution_messages)。
# 自動配置(StaffAllocator の先頭)で守っている配置場所の条件が、交代・休憩・手動の入れ替えのあとの時間割で
# 崩れている時間を知らせる。時間割は入れ替えない(知らせだけ)。
# 数え方・どの班に出すかは資格の知らせ(QualificationShortageBook の先頭)と同じ:
# その日の現場全体のコマを1回だけ読み、配置場所ごとに時間の重なりで区切って見る。続く時間はまとめる。
# 評価(S〜D)と「その配置場所が初めてか」(時間割の「初」の印と同じ)は、ScoreBook で引く。
#
# 知らせること:
# - 2人以上の配置場所に、その時間に入っている人(2人以上)が全員 C・D、または全員その配置場所が初めて
#   →「10:00〜10:30 の「正面ゲート」（2名）は、ここが初めての人だけです」
#   →「…「正面ゲート」（2名）に B以上の人がいません（C・D の人だけです）」
# - 重要な配置場所に、その時間に C・D の人だけが入っている →「…「正面ゲート」（重要）に B以上の人がいません（C・D の人だけです）」
#   (自動配置は重要な配置場所に S → A → B → C の順に入れ、D は入れない。StaffAllocator・Staff の先頭)
# 文は「いません」の形の注意にそろえる(説明に読めて見落とされたため。2026-12-04 本番の画面の見直し)。
# 評価(S〜D)の意味は、時間割の画面の「お知らせ」の中の凡例(StaffsHelper#grade_legend)で見られる
# - 重要な配置場所に、その時間に D(要注意人物)の人が入っている(手動で入れたときなど。2026-12-04 本番の画面の見直し 8)
#   →「…「正面ゲート」（重要）に要注意（D）の山田さんが入っています」(CautionPlacementAlert)
# - 「A以上が◯人は必要」の配置場所で、その時間の A以上が足りない(入っている人数より多くは求めない)
#   →「…「正面ゲート」（A以上 1名必要）に A以上の人がいません」
# 知らせないこと:
# - 1人の配置場所に、初めての人が1人で入る(重要度の低い配置場所なら普通のこと)
# - 人が入っていない時間(表の「空き」)
# - 「近くの配置場所に慣れた人がいるか」(配置場所どうしの近さが分からないので扱わない)
class ExperienceShortageBook
  # 知らせ1行。owner_ids はその配置場所が入っている班(人ごとの表で、同じ知らせを2回並べないのに使う)。
  # kind は知らせの種類(Segment と同じ。重要な配置場所の知らせだけ強い見た目にするのに使う)
  Entry = Data.define(:text, :own, :owner_ids, :kind)

  MAX_TIMES = QualificationShortageBook::MAX_TIMES

  # kind: :first_only(全員初めて) / :cd_only(全員 C・D) / :first_cd(両方) / :important_cd(重要な配置場所に C・D だけ) /
  #       :important_d(重要な配置場所に D の人) / :a_short(A以上が足りない)。
  #       have は :a_short のときの A以上の人数、:important_d のときの D の人の名前の配列
  Segment = Data.define(:post, :kind, :from, :to, :have, :group_ids)

  def initialize(date)
    duty = ScheduleSlot.where(work_date: date, slot_type: :duty).where.not(post_id: nil).includes(:staff, :post).to_a
    @score_book = ScoreBook.new(duty.map(&:staff).compact.uniq, date)
    @owners = RotationGroupPost.where(post_id: duty.map(&:post_id).uniq).pluck(:post_id, :rotation_group_id)
                               .each_with_object(Hash.new { |h, k| h[k] = Set.new }) { |(post_id, group_id), h| h[post_id] << group_id }
    @segments = duty.group_by(&:post_id).flat_map { |_, slots| segments(slots) }
    @entries = {}
  end

  # その班に出す知らせ(Entry の配列)
  def entries_for(group_id)
    @entries[group_id] ||= begin
      picked = @segments.select { |segment| own?(segment.post, group_id) || segment.group_ids.include?(group_id) }
      picked.group_by { |segment| [ segment.post, segment.kind ] }
            .sort_by { |(post, _), segments| [ segments.map(&:from).min, post.id ] }
            .map { |(post, kind), segments| Entry.new(text: text(post, kind, segments), own: own?(post, group_id), owner_ids: @owners[post.id].to_a, kind:) }
    end
  end

  private

  def own?(post, group_id) = @owners[post.id].include?(group_id)

  def segments(slots)
    post = slots.first.post
    edges = slots.flat_map { |slot| [ slot.start_minute, slot.end_minute ] }.uniq.sort
    edges.each_cons(2).flat_map do |from, to|
      covering = slots.select { |slot| slot.start_minute < to && slot.end_minute > from }
      next [] if covering.empty?

      people = covering.map(&:staff).compact.uniq
      group_ids = covering.map(&:rotation_group_id).uniq
      kinds(post, people).map { |kind, have| Segment.new(post:, kind:, from:, to:, have:, group_ids:) }
    end
  end

  # その時間の配置場所の人で、知らせることの種類([種類, A以上の人数] の配列)
  def kinds(post, people)
    found = []
    cd_only = people.all? { |staff| c_or_d?(staff) }
    if (post.required_count || 1) >= 2 && people.size >= 2
      first_only = people.all? { |staff| @score_book.first_time?(staff, post) }
      if first_only && cd_only && !post.important? then found << [ :first_cd, nil ]
      elsif first_only then found << [ :first_only, nil ]
      elsif cd_only && !post.important? then found << [ :cd_only, nil ]
      end
    end
    found << [ :important_cd, nil ] if post.important? && cd_only
    cautious = people.select { |staff| @score_book.caution?(staff) }
    found << [ :important_d, cautious.map(&:name) ] if post.important? && cautious.any?
    need = [ post.min_a_count.to_i, people.size ].min
    have = people.count { |staff| @score_book.a_or_above?(staff) }
    found << [ :a_short, have ] if have < need
    found
  end

  def c_or_d?(staff) = @score_book.c?(staff) || @score_book.caution?(staff)

  # 「10:00〜10:30、11:00〜11:30 の「正面ゲート」（2名）は、ここが初めての人だけです」
  def text(post, kind, segments)
    ranges = merge(segments.map { |segment| [ segment.from, segment.to ] })
    labels = ranges.first(MAX_TIMES).map { |from, to| "#{ShiftClock.label(from)}〜#{ShiftClock.label(to)}" }
    rest = ranges.size - labels.size
    when_text = labels.join("、") + (rest.positive? ? " ほか#{rest}回" : "")
    place = "#{when_text} の「#{post.name}」"
    case kind
    when :first_only then "#{place}（#{post.required_count}名）は、ここが初めての人だけです"
    when :cd_only then "#{place}（#{post.required_count}名）に B以上の人がいません（C・D の人だけです）"
    when :first_cd then "#{place}（#{post.required_count}名）は、ここが初めての人だけで、B以上の人もいません"
    when :important_cd then "#{place}（重要）に B以上の人がいません（C・D の人だけです）"
    when :important_d then "#{place}（重要）に要注意（D）の#{segments.flat_map(&:have).uniq.map { |name| "#{name}さん" }.join("、")}が入っています"
    when :a_short
      segments.all? { |segment| segment.have.zero? } ? "#{place}（A以上 #{post.min_a_count}名必要）に A以上の人がいません" : "#{place}（A以上 #{post.min_a_count}名必要）は A以上が足りません"
    end
  end

  # 続いている時間([開始, 終了] の分)を1つにまとめる
  def merge(ranges)
    ranges.sort.each_with_object([]) do |(from, to), merged|
      if merged.any? && merged.last[1] >= from
        merged.last[1] = [ merged.last[1], to ].max
      else
        merged << [ from, to ]
      end
    end
  end
end
