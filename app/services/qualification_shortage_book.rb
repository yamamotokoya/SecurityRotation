# 時間割の画面の資格の知らせ(RotationGroupsHelper#qualification_shortages_for)。
# その日の現場全体の勤務のコマと資格を1回だけ読み、班ごとの知らせを班の ID でためておく
# (班がいくつあっても、読み込みの回数は増えない)。
#
# 数え方:
# - 資格が要る配置場所に、その時間に入っている人で数える(班のメンバー全体ではない。
#   班の中だけで回す時間割は、交代で資格の無い人が資格の要る配置場所に入ることがあるため)
# - 同じ配置場所の人は、開始時刻ではなく時間の重なりで数える(交代時間の違う班・例外配置で入った人も合わせる)。
#   配置場所ごとに、入っている人が変わる時刻で時間を区切り、区切りごとに見る
# - 時間割を作ったあとに手動で入れ替えたコマ・例外のコマも、今の時間割のとおりに数える
# - 人が入っていない時間(表の「空き」)は知らせない。資格者が2名要る配置場所に1人しかいないときは、
#   その1人が資格者なら知らせない(足りない人数は「空き」で分かる)
# どの班に出すか:
# - 班の配置場所(RotationGroupPost)は、その日のその配置場所の全部の時間を、その班に出す
# - ほかの班の配置場所(例外配置で入った・班に入っていない配置場所)は、この班の人が入った時間だけを出す
class QualificationShortageBook
  # 知らせ1行。owner_ids はその配置場所が入っている班(人ごとの表で、同じ知らせを2回並べないのに使う)
  Entry = Data.define(:text, :own, :owner_ids)

  # 知らせに並べる時間の数(多いときは「ほか◯回」にまとめる。スマホで長くなりすぎないように)
  MAX_TIMES = 6

  # 時間の区切り。group_ids はその時間にその配置場所へ人が入っている班
  Segment = Data.define(:post, :requirement, :from, :to, :have, :group_ids)

  def initialize(date)
    duty = ScheduleSlot.where(work_date: date, slot_type: :duty).where.not(post_id: nil).includes(:staff, :post).to_a
    @requirements = QualificationBook.requirements_by_post(duty.map(&:post_id).uniq)
    duty = duty.select { |slot| @requirements.key?(slot.post_id) }
    @owners = RotationGroupPost.where(post_id: @requirements.keys).pluck(:post_id, :rotation_group_id)
                               .each_with_object(Hash.new { |h, k| h[k] = Set.new }) { |(post_id, group_id), h| h[post_id] << group_id }
    @book = QualificationBook.new(duty.map(&:staff).compact.uniq)
    @segments = duty.group_by(&:post_id).flat_map { |post_id, slots| shortage_segments(post_id, slots) }
    @entries = {}
  end

  # その班に出す知らせ(Entry の配列)
  def entries_for(group_id)
    @entries[group_id] ||= begin
      picked = @segments.select { |segment| own?(segment.post, group_id) || segment.group_ids.include?(group_id) }
      picked.group_by { |segment| [ segment.post, segment.requirement ] }
            .sort_by { |(post, _), segments| [ segments.map(&:from).min, post.id ] }
            .map { |(post, requirement), segments| Entry.new(text: text(post, requirement, segments), own: own?(post, group_id), owner_ids: @owners[post.id].to_a) }
    end
  end

  private

  def own?(post, group_id) = @owners[post.id].include?(group_id)

  def shortage_segments(post_id, slots)
    edges = slots.flat_map { |slot| [ slot.start_minute, slot.end_minute ] }.uniq.sort
    edges.each_cons(2).flat_map do |from, to|
      covering = slots.select { |slot| slot.start_minute < to && slot.end_minute > from }
      next [] if covering.empty?

      people = covering.map(&:staff).compact.uniq
      @requirements.fetch(post_id).filter_map do |req|
        have = people.count { |staff| @book.qualified?(staff, req.qualification_id) }
        next if have >= [ req.required_count, people.size ].min

        Segment.new(post: covering.first.post, requirement: req, from:, to:, have:, group_ids: covering.map(&:rotation_group_id).uniq)
      end
    end
  end

  # 「08:30〜09:00、09:30〜10:00 の「正門」（必要な資格: 施設警備2級）に資格者がいません」
  def text(post, req, segments)
    ranges = merge(segments.map { |segment| [ segment.from, segment.to ] })
    labels = ranges.first(MAX_TIMES).map { |from, to| "#{ShiftClock.label(from)}〜#{ShiftClock.label(to)}" }
    rest = ranges.size - labels.size
    when_text = labels.join("、") + (rest.positive? ? " ほか#{rest}回" : "")
    need = req.required_count > 1 ? "・#{req.required_count}名" : ""
    state = segments.all? { |segment| segment.have.zero? } ? "資格者がいません" : "資格者が足りません"
    "#{when_text} の「#{post.name}」（必要な資格: #{req.qualification.name}#{need}）に#{state}"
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
