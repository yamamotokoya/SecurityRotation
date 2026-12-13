# 配置場所の型(rotation_type)・循環グループ名(rotation_group_code)に合わせて、
# 実際にどの RotationGroup に入っているか(rotation_group_posts)をその場で揃える。
# 配置場所の画面と循環グループの画面の両方から呼ぶ。
#
# これをしないと、配置場所側の項目は変わっても、時間割画面などが見る
# rotation_group_posts は次に「一括生成」するまで古いままで、
# 「編集して一覧に戻っても反映されていない」ように見えてしまう。
#
# 出勤が上限を超えた日(AttendanceLimit#exceeded?)は、時間割の有る班だけ作り直し、メンバーがいて時間割の無い班は
# 一から作らない(時間割の見直しは止めず、新しく作ることだけ止める。AttendanceLimit の先頭)。
# sync! は、そうして作らなかった班の名前を返す。呼び出し元(配置場所・班の画面)が上限の案内を出す
#
# 済んだ日(WorkDay.closed? の先頭)を開いたまま配置場所・ローテーションを編集したときは、入るグループ(リンク)だけを揃え、
# その日の時間割は消さず・作り直さない(済んだ日の時間割は見るだけ。明日以降の日を開いて編集したときに今日の時間割を
# 変えないのと同じく、ほかの日の時間割も変えない)
#
# ■ 勤務を分けた現場(SiteShift の先頭)
# ローテーションは勤務ごとの写しなので、元(勤務の無いローテーション)と、勤務ごとに今の勤務(Current.site_shift)を切り替えて揃える。
# 「古いつながり」は、入るべきローテーションと同じ勤務の中だけで探す(ほかの勤務の写しのつながりを古いと見て、
# 写しのコマを消さないように)。
# - 元: つながりだけ揃える(分けた現場では元で時間割を作らない)
# - 勤務: 入るべき写しか、この配置場所のつながりがある勤務だけ揃えて、その勤務の人で作り直す
#   (写しは使うときに作る〈RotationGroup.for_post!〉。まだ写しの無い勤務には作らない)
class PostGroupMembership
  def self.sync!(post, date: Current.work_date) = new(post, date).sync!

  # 勤務を分けた現場で、元と勤務ごとに今の勤務を切り替えて yield する(勤務。元のときは nil)。
  # 分けていない現場では、今のまま1回だけ
  def self.each_shift(site = Current.site)
    return yield(Current.site_shift) unless site&.split_shifts?

    ([ nil ] + site.shift_list).each { |shift| Current.set(site_shift: shift) { yield shift } }
  end

  def initialize(post, date)
    @post = post
    @date = date
  end

  def sync!
    site = Current.site
    return sync_here!(regenerate: true) unless site&.split_shifts?

    skipped = []
    self.class.each_shift(site) do |shift|
      if shift.nil?
        sync_here!(regenerate: false)
      elsif used_in_current_shift?
        skipped |= sync_here!(regenerate: true)
      end
    end
    skipped
  end

  private

  # 今の勤務に、入るべき写しか、この配置場所のつながりがあるか
  def used_in_current_shift?
    name = RotationGroup.name_for(@post)
    RotationGroup.exists?(name:) || RotationGroupPost.where(post_id: @post.id, rotation_group_id: RotationGroup.select(:id)).exists?
  end

  # 今の勤務(分けていない現場は現場全体)の中で揃える。regenerate: 関わるローテーションの時間割を作り直すか
  def sync_here!(regenerate:)
    target_group = RotationGroup.for_post!(@post)
    affected_groups = [ target_group ]
    # 作り直す前の時間割の有無(上限を超えた日に、一から作ることになるかの判定に使う)
    had_slots = { target_group.id => target_group.slots_on(@date).exists? }
    closed = WorkDay.closed?(@date)
    # 元・写しのうち、入るべきローテーションと同じ勤務のもの
    same_shift = RotationGroup.unscoped.where(site_id: target_group.site_id, site_shift_id: target_group.site_shift_id).select(:id)

    # 入るべきグループ以外に残っている古いリンクは外す(グループから抜けた/移った)
    RotationGroupPost.where(post_id: @post.id, rotation_group_id: same_shift).where.not(rotation_group_id: target_group.id).find_each do |stale_link|
      stale_group = stale_link.rotation_group
      had_slots[stale_group.id] = stale_group.slots_on(@date).exists?
      # 掃除するのは編集中の日付以降のコマだけ(過去の時間割は記録として残す)
      preserve_and_destroy(stale_group.schedule_slots.where(post_id: @post.id, work_date: @date..)) unless closed
      stale_group.post_ids -= [ @post.id ]

      # 担当の配置場所が無くなったグループに残った休憩・待機のコマも、
      # 編集中の日付以降の分は消す
      preserve_and_destroy(stale_group.schedule_slots.where(work_date: @date..)) if stale_group.posts.empty? && !closed

      # 循環グループは、空になっても交代時間・巡回順序などの設定ごと残す。
      # 交代ありの配置・固定配置の専用グループは、その配置場所1つと一体なので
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
    return [] if closed || !regenerate

    limit = AttendanceLimit.new(@date)
    skipped = []
    affected_groups.uniq.each do |group|
      next skipped << group.name if limit.blocks_new_schedule?(group, had_slots: had_slots.fetch(group.id, false))

      RotationScheduleGenerator.new(group, date: @date, assignments: Current.work_day&.assignments).call
    end
    skipped
  end

  # 消すコマのうち、まだ記録になっていない日(今日以前)の分は、記録へ先に残してから消す
  def preserve_and_destroy(slots)
    ScheduleRecorder.preserve!(slots)
    slots.destroy_all
  end
end
