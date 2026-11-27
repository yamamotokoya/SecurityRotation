# 時間割のマスを押したときに選べる配置場所(ScheduleOverride の先頭)。
# そのコマの時刻に「必要な時間」(Post の先頭)が重なる、その日に必要な配置場所だけ。
# 必要な時間を決めていない(一日中の)配置場所と、そのコマで今入っている配置場所は出さない。
# その時刻にもう必要人数が入っている配置場所も出さない(回しても2人目になるだけのため。2026-11-26 作り手の決め)。
# 1つの画面で何度も引くので、日付ごとに配置場所を1回だけ読む
class SlotChoices
  def initialize(date)
    @date = date
  end

  # [配置場所, ...](名前の順)
  def posts_for(slot) = posts_between(slot.start_minute, slot.end_minute).reject { |post| post.id == slot.post_id }

  def posts_between(from, to)
    timed_posts.select { |post| post.needed_between?(from, to) && filled_count(post, from, to) < [ post.required_count.to_i, 1 ].max }
  end

  private

  # その時刻に、その配置場所で仕事(duty)のコマに入っている人の数
  def filled_count(post, from, to)
    duty_slots.fetch(post.id, []).select { |slot| slot.start_minute < to && slot.end_minute > from }.map(&:staff_id).uniq.size
  end

  def duty_slots
    @duty_slots ||= ScheduleSlot.duty.where(work_date: @date, post_id: timed_posts.map(&:id)).group_by(&:post_id)
  end

  def timed_posts
    @timed_posts ||= Post.active_on(@date).where.not(need_start_minute: nil).where.not(need_end_minute: nil).order(:name).to_a
  end
end
