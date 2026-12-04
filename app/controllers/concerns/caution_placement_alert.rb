# 評価 D(要注意人物。Staff の先頭)の人を、手動で「重要な配置場所」(Post#important。ローテーション単位の扱いを含む)に
# 入れたときの知らせ(2026-12-04 本番の画面の見直し 8)。
#
# 自動配置(StaffAllocator の先頭)は D の人を重要な配置場所に入れないので、起きるのは手動で動かしたときだけ。
# 止めずに入れ、画面を読み直したときの上の帯(flash[:alert])で「D（要注意）の◯◯さんを重要な配置場所「◯◯」に入れました」と知らせる。
# 入れたままの間は、配置の画面ではカードと「気をつけること」、時間割の画面では「お知らせ」に注意が残る
# (RotationsHelper#important_member_caution_text・ExperienceShortageBook の :important_d)。
# 評価はスタッフに見せないので、この知らせは責任者の画面だけに出す(共有リンクには出さない)。
module CautionPlacementAlert
  extend ActiveSupport::Concern

  private

  # 配置の画面(名札のドラッグ・入れ替え)。moves は { スタッフID => 入れた先(配置場所の ID・"standby:班"・"unassigned") }
  def caution_move_messages(moves, date = Current.work_date)
    staffs = Staff.where(id: moves.keys).select(&:caution?).index_by(&:id)
    return [] if staffs.empty?

    clusters = Post.active_on(date).includes(:post_activations).to_a.group_by { |post| RotationScheduleGenerator.group_key_for(post, date) }
    moves.filter_map do |staff_id, to_id|
      next unless (staff = staffs[staff_id])

      who = "D（要注意）の#{staff.name}さん"
      if to_id.to_s.start_with?("standby:")
        key, posts = clusters.find { |k, _| RotationScheduleGenerator.cluster_id(k) == to_id.delete_prefix("standby:") }
        important = Array(posts).select(&:important?)
        next if important.empty?

        "#{who}を、重要な配置場所「#{important.map(&:name).join('」「')}」#{rotation_words(key)}の待機に入れました（交代でこの配置場所にも入ります）"
      elsif (post = clusters.values.flatten.find { |p| p.id.to_s == to_id.to_s })
        key = RotationScheduleGenerator.group_key_for(post, date)
        important = clusters[key].select(&:important?)
        next if important.empty?

        if post.important?
          "#{who}を重要な配置場所「#{post.name}」に入れました"
        else
          "#{who}を、重要な配置場所「#{important.map(&:name).join('」「')}」のあるローテーション「#{key.last}」に入れました（交代でこの配置場所にも入ります）"
        end
      end
    end
  end

  # ローテーションの待機なら「のあるローテーション「A」」、1つの配置場所の待機なら空
  def rotation_words(key) = key && RotationScheduleGenerator.rotation_key?(key) ? "のあるローテーション「#{key.last}」" : ""

  # 時間割の画面。staff_ids の人のうち D の人が、重要な配置場所に入っているコマの印(変える前と後を比べる)
  def caution_duty_marks(staff_ids, date)
    cautious = Staff.where(id: staff_ids.compact.uniq).select(&:caution?).map(&:id)
    return Set.new if cautious.empty?

    ScheduleSlot.where(work_date: date, staff_id: cautious, slot_type: :duty).where(post_id: Post.where(important: true).select(:id))
                .map { |slot| [ slot.staff_id, slot.post_id, slot.start_minute, slot.end_minute ] }.to_set
  end

  # 変える前(before)に無く、変えた後にある D の人の重要な配置場所のコマを、人と配置場所ごとに1行で
  def caution_duty_messages(before, staff_ids, date)
    added = caution_duty_marks(staff_ids, date) - before
    return [] if added.empty?

    staffs = Staff.where(id: added.map(&:first)).index_by(&:id)
    posts = Post.where(id: added.map(&:second)).index_by(&:id)
    added.group_by { |staff_id, post_id, _, _| [ staff_id, post_id ] }.map do |(staff_id, post_id), marks|
      "D（要注意）の#{staffs[staff_id].name}さんを重要な配置場所「#{posts[post_id].name}」（#{time_ranges(marks.map { |m| m.last(2) })}）に入れました"
    end
  end

  # [[開始, 終了], ...](分)を、続く時間をまとめて「10:00〜11:00、13:00〜13:30」に
  def time_ranges(ranges)
    merged = ranges.sort.each_with_object([]) do |(from, to), list|
      if list.any? && list.last[1] >= from then list.last[1] = [ list.last[1], to ].max
      else list << [ from, to ]
      end
    end
    merged.map { |from, to| "#{ShiftClock.label(from)}〜#{ShiftClock.label(to)}" }.join("、")
  end

  # 知らせを上の帯(flash[:alert])に足す。ほかの知らせ(来る時刻の前など)があれば続ける
  def add_caution_alert(messages)
    return if messages.empty?

    text = messages.map { |message| "#{message.delete_suffix('。')}。" }.join
    flash[:alert] = [ flash[:alert].presence, text ].compact.join
  end
end
