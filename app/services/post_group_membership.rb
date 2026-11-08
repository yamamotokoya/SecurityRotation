# 配置場所の型(rotation_type)・循環グループ名(rotation_group_code)に合わせて、
# 実際にどの RotationGroup に入っているか(rotation_group_posts)をその場で揃える。
# 配置場所の画面と循環グループの画面の両方から呼ぶ。
#
# これをしないと、配置場所側の項目は変わっても、時間割画面などが見る
# rotation_group_posts は次に「一括生成」するまで古いままで、
# 「編集して一覧に戻っても反映されていない」ように見えてしまう。
class PostGroupMembership
  def self.sync!(post, date: Current.work_date) = new(post, date).sync!

  def initialize(post, date)
    @post = post
    @date = date
  end

  def sync!
    # 例外専用の配置場所は、普段のローテーション(RotationGroup)には入れない
    return unlink_from_all! if @post.exception_only?

    target_group = RotationGroup.for_post!(@post)
    affected_groups = [ target_group ]

    # 入るべきグループ以外に残っている古いリンクは外す(グループから抜けた/移った)
    RotationGroupPost.where(post_id: @post.id).where.not(rotation_group_id: target_group.id).find_each do |stale_link|
      stale_group = stale_link.rotation_group
      # 掃除するのは編集中の日付以降のコマだけ(過去の時間割は記録として残す)
      preserve_and_destroy(stale_group.schedule_slots.where(post_id: @post.id, work_date: @date..))
      stale_group.post_ids -= [ @post.id ]

      # 担当の配置場所が無くなったグループに残った休憩・待機のコマも、
      # 編集中の日付以降の分は消す
      preserve_and_destroy(stale_group.schedule_slots.where(work_date: @date..)) if stale_group.posts.empty?

      # 循環グループは、空になっても交代時間・巡回順序などの設定ごと残す。
      # 単独交代・固定配置の専用グループは、その配置場所1つと一体なので
      # 空になれば消す(過去の時間割が残るものは記録として残す)
      if stale_group.posts.empty? && !stale_group.multi_post? && !stale_group.schedule_slots.exists?
        stale_group.destroy
      else
        affected_groups << stale_group
      end
    end

    target_group.post_ids |= [ @post.id ] unless target_group.post_ids.include?(@post.id)

    # 新しく入ったグループにスタッフを引き継ぐことはしない(各グループは
    # ほかのグループの割り当てを見ずに時間割を作るため、同じ人が同じ時間に
    # 二重に配置される事故が実際に起きた)。関わるグループだけ作り直す。
    # スタッフがまだいないグループでは何もせず false が返るだけ
    affected_groups.uniq.each do |group|
      RotationScheduleGenerator.new(group, date: @date, assignments: Current.work_day&.assignments).call
    end
  end

  private

  # 消すコマのうち、まだ記録になっていない日(今日以前)の分は、記録へ先に残してから消す
  def preserve_and_destroy(slots)
    ScheduleRecorder.preserve!(slots)
    slots.destroy_all
  end

  # 例外専用に変えたときの「脱退」。入っていたグループを全部外し、
  # 担当の配置場所が無くなったグループは消す
  def unlink_from_all!
    RotationGroupPost.where(post_id: @post.id).find_each do |link|
      group = link.rotation_group
      preserve_and_destroy(group.schedule_slots.where(post_id: @post.id, work_date: @date..))
      group.post_ids -= [ @post.id ]
      next unless group.posts.empty?

      preserve_and_destroy(group.schedule_slots.where(work_date: @date..))
      group.destroy unless group.schedule_slots.exists?
    end
  end
end
