# 時間割で、交代ありの配置場所にだれも入っていない(必要人数に足りない)時間の知らせ(2026-12-11。新しく使い始めた人の目線の確かめ)。
# 人が足りない日(出勤3人・必要4人など)は、ローテーションの配置場所のどこかが空く。場所ごとの表には「空き」と出るが、
# 知らせに出ないと気づかないため、時間割の画面(班ごとの知らせ)と配置の画面の「気をつけること」に出す。
#
# 数え方:
# - その日にそのローテーションで回している配置場所(場所ごとの表で「空き」を出す配置場所と同じ。
#   RotationGroupsHelper#place_matrix_columns の watch_gap)を見る
# - 見る時間は、そのローテーションのコマのある時間(最初のコマの始まり〜最後のコマの終わり)のうち、配置場所の必要な時間の中
# - その配置場所に入っている人は、ローテーションを問わずその日の勤務のコマで数える(休憩回し・名札の入れ替え・マスの変更で入った人も)
# - マスの変更でわざと空けた時間(ScheduleOverride#vacated_post_id)は、空きに数えない(表でも「（休憩で空き）」と出す)
# 見ないもの:
# - 交代なしの配置(固定)。休憩は配置場所の「休憩の時間」で決めるので、その時間は空いてよい。休憩の無い人は別の知らせで出す
# - どこにも組み込まない必要な時間のある配置場所(OpenPostFiller)。そちらは OpenPostFiller.gaps で別に出す
class PostGapBook
  # 空き1つ分。from・to は勤務日の0時からの分。short は足りない人数(必要人数 - いた人数。だれもいなければ必要人数)
  Gap = Data.define(:post, :group_id, :from, :to, :short, :required)

  def initialize(date)
    @date = date
    @slots = ScheduleSlot.where(work_date: date).to_a
    @gaps = @slots.empty? ? [] : build_gaps
  end

  def gaps = @gaps

  # そのローテーションに出す知らせ(文の配列)。時間割の画面の班ごとの知らせ
  def texts_for(group_id) = texts(@gaps.select { |gap| gap.group_id == group_id })

  # 配置場所ごとの知らせ({ 配置場所 => 文 })。配置の画面の「気をつけること」に使う(「時間割では、」を付ける)
  def texts_by_post = @gaps.group_by(&:post).transform_values { |gaps| "時間割では、#{texts(gaps).first}" }

  private

  def build_gaps
    posts = Post.activated_on(@date).includes(:post_activations).to_a
    sources = Post.open_sources(@date, posts)
    watched = posts.reject { |post| post.open_on?(@date, sources:) }.index_by(&:id)
    duty = @slots.select { |slot| slot.duty? && slot.post_id }.group_by(&:post_id)
    vacated = OpenPostFiller.vacated_spans(@date, watched.keys, @slots)
    slots_by_group = @slots.group_by(&:rotation_group_id)
    groups = RotationGroup.where(id: slots_by_group.keys).where.not(rotation_type: :fixed).includes(:rotation_group_posts)

    groups.flat_map do |group|
      day_from = slots_by_group[group.id].map(&:start_minute).min
      day_to = slots_by_group[group.id].map(&:end_minute).max
      group.rotation_group_posts.filter_map { |link| watched[link.post_id] }.flat_map do |post|
        # 交代ありの配置の班では、その日だけ単独で使う配置場所(Post#solo_on?)は回さない(単独の班の表に出る)
        next [] if group.multi_post? && post.solo_on?(@date)

        covered = duty.fetch(post.id, []) + vacated.fetch(post.id, [])
        need = post.required_count.to_i
        windows(post, day_from, day_to).flat_map do |from, to|
          OpenPostFiller.missing_ranges(from, to, covered, need).map do |a, b|
            have = covered.count { |slot| slot.start_minute <= a && slot.end_minute >= b }
            Gap.new(post:, group_id: group.id, from: a, to: b, short: need - have, required: need)
          end
        end
      end
    end
  end

  # day_from〜day_to のうち、配置場所の必要な時間の中(一日中なら全部)。夜勤の日は日をまたいだ同じ時刻とも比べる
  def windows(post, day_from, day_to)
    return [ [ day_from, day_to ] ] if post.all_day?

    OpenPostFiller::SHIFTS.filter_map do |shift|
      from = [ post.need_start_minute + shift, day_from ].max
      to = [ post.need_end_minute + shift, day_to ].min
      [ from, to ] if from < to
    end
  end

  # 「「入口」の12:30〜13:00はだれも入っていません。出勤を増やすか、…」配置場所ごとに1文。
  # 足りない人数が違う時間は、まとめずに書き分ける(2人要る配置場所に1人しかいない時間と、だれもいない時間)
  def texts(gaps)
    gaps.group_by(&:post).sort_by { |post, list| [ list.map(&:from).min, post.id ] }.map do |post, list|
      parts = list.sort_by(&:from).chunk_while { |a, b| a.short == b.short }.map do |chunk|
        ranges = merge(chunk.map { |gap| [ gap.from, gap.to ] }).map { |from, to| "#{ShiftClock.label(from)}〜#{ShiftClock.label(to)}" }.join("・")
        gap = chunk.first
        gap.short >= gap.required ? "#{ranges}はだれも入っていません" : "#{ranges}は#{gap.short}人足りません"
      end
      "「#{post.name}」の#{parts.join("。")}。出勤を増やすか、その日に必要な配置場所・必要な時間を見直してください。"
    end
  end

  def merge(ranges)
    ranges.sort.each_with_object([]) do |(from, to), merged|
      merged.last && merged.last[1] == from ? merged.last[1] = to : merged << [ from, to ]
    end
  end
end
