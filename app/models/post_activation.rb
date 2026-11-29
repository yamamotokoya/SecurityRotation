# 「配置場所登録」と「その配置場所が本日必要かどうか」を分離するための
# レコード。スタッフの WorkHistory（出勤登録）と同じ考え方で、
# ポスト×日付の単位で「今日は必要」を記録する。
#
# ■ 基本の配置場所(Post#base_post。ROADMAP 2-14)
# その日の「必要」をまだ決めていない日は、基本の配置場所を「必要」(単独で使う印は無し)にする。
# 決めたかどうかの見分け(decided_on?):
# - その日の「必要」が1つでもあれば、決めた日
# - 1つも無い日は、WorkDay#posts_decided の印で見分ける。手動で外した(destroy)・ひな形を当てはめた・
#   ほかの日からコピーした(replace_on!)・基本の配置場所を埋めたときに印を付けるので、全部外した日は
#   「必要 0」のまま、基本の配置場所は戻らない
# - 必要が1つも無く、印も無い日が「まだ決めていない日」
# 書き込むのは、その日の必要の一覧を初めて読むとき(Post.active_on・Post#active_on?・set!)。
# WorkDay.for と同じく、読むときに作る。ただし:
# - 日本時間の今日より前の日には書かない(過去の日は記録なので、開いただけで増やさない)。
#   夜勤の最中に前の日を開く場面(ApplicationController#follow_running_night_shift)は、前の日に時間割が
#   あるときだけなので、その日はもう決めた日になっている
# - 見るだけの画面(共有リンクの並べ替え)は Post.activated_on で読み、書かない
# - 基本の配置場所が1つも無ければ何も書かない(印も付けない)ので、あとで基本の配置場所を決めれば、
#   まだ決めていない日にはそれが入る
# ■ 基本のローテーション(RotationGroup#base_rotation。ROADMAP 2-14 の1)
# まだ決めていない日は、基本のローテーションに入っている配置場所(基本の配置場所でなくても)も「必要」にする
# (daily_base_post_ids)。入っているかは、配置場所の側のローテーション名(Post#in_cycle?)で見る。
# 基本の配置場所と同じく、入れるのは書き込むときだけ。あとでローテーションから配置場所を外す・ローテーションを
# 消す・印を外しても、すでに決めた日の「必要」は変えない(まだ決めていない日には、外したあとの中身が入る)。
# ■ あとで基本にしたとき(2026-11-28 作り手の声)
# 配置場所を基本にした・基本のローテーションにした・基本のローテーションに配置場所を入れたときは、
# もう決めた日のうち今日以降の日にも、その配置場所を「必要」に足す(add_base_posts_to_decided_days!)。
# 決めた日には入らないままだと、「基本にしたのに配置場所の画面で不要と出る」ことになるため。
# 今日より前の日(記録)は変えない。基本を外したときは、すでに「必要」の日から外さない。
# 決めたかの確かめは、1つの画面(リクエスト)の中では現場・日付ごとに1回だけ(Current.checked_post_days)。
# 配置場所を消して(Post の destroy)その日の必要が無くなったときは、手動で外したことにしない。
# この仕組みを入れる前の日(今日より前)は、マイグレーションで決めた日にしてある。
class PostActivation < ApplicationRecord
  include ScopedThroughParent
  scoped_through :post

  belongs_to :post

  validates :active_date, presence: true
  validates :post_id, uniqueness: { scope: :active_date }

  # 手動で外したら、その日は決めた日(全部外しても基本の配置場所を戻さない)
  after_destroy { WorkDay.mark_posts_decided!(active_date, site_id: post.site_id) unless destroyed_by_association }

  # solo: 循環グループに入っている配置場所を、その日はグループで回さず交代ありの配置として使う

  # その日に必要な配置場所と、単独で使うかどうか({ post_id => solo })
  def self.entries_on(date) = where(active_date: date).pluck(:post_id, :solo).to_h

  # その日に必要にする(すでに必要なら、使い方だけ切り替える)
  def self.set!(post, date, solo: false)
    fill_base_posts_on!(date)
    activation = find_or_initialize_by(post:, active_date: date)
    activation.update!(solo:)
    activation
  end

  # ★ 追加: 指定日の「必要」設定を、entries({ post_id => solo })の内容にまるごと置き換える
  # (ひな形の適用・指定日からのコピーで使う)。空で置き換えても決めた日になる
  def self.replace_on!(date, entries)
    transaction do
      WorkDay.mark_posts_decided!(date) if Current.site
      where(active_date: date).where.not(post_id: entries.keys).delete_all
      Post.where(id: entries.keys).find_each { |post| set!(post, date, solo: entries[post.id]) }
    end
  end

  # まだ決めていない日も含めた、その日に必要な配置場所({ post_id => solo })。書き込まない。
  # まだ決めていない日は、基本の配置場所(単独で使う印は無し)。ほかの日からのコピー・ひな形の保存で使う
  def self.entries_with_base_on(date)
    return entries_on(date) if Current.site.nil? || decided_on?(date)

    daily_base_post_ids.index_with(false)
  end

  # その日の「必要」を決めたか(先頭の「基本の配置場所」)。今の現場の配置場所全部で見る
  # (呼んだ側の絞り込み〈Post.where など〉を引き継がない)
  def self.decided_on?(date)
    return false if Current.site.nil?

    unscoped.where(active_date: date, post_id: site_posts.select(:id)).exists? ||
      WorkDay.unscoped.where(site_id: Current.site.id, date:, posts_decided: true).exists?
  end

  # まだ決めていない日なら、基本の配置場所を「必要」にする。今の現場(Current.site)の分だけ。
  # 今日より前の日には書かない。戻り値は使わない
  def self.fill_base_posts_on!(date)
    return if Current.site.nil? || date.nil? || date < Date.current

    key = [ Current.site.id, date ]
    checked = (Current.checked_post_days ||= Set.new)
    return if checked.include?(key)

    checked << key unless write_base_posts!(date) == :retry
  end

  # あとで基本にした配置場所(post_ids)を、もう決めた日のうち今日以降の日に「必要」で足す(先頭の「あとで基本にしたとき」)。
  # 今は基本でない配置場所(基本を外した・例外専用など)は足さない。まだ決めていない日は、読むときに入るので書かない
  def self.add_base_posts_to_decided_days!(post_ids)
    return if Current.site.nil? || post_ids.blank?

    post_ids = post_ids & daily_base_post_ids
    return if post_ids.empty?

    today = Date.current
    dates = unscoped.where(post_id: site_posts.select(:id)).where(active_date: today..).distinct.pluck(:active_date) |
            WorkDay.unscoped.where(site_id: Current.site.id, posts_decided: true, date: today..).pluck(:date)
    return if dates.empty?

    posts = site_posts.where(id: post_ids).to_a
    transaction do
      dates.each do |date|
        posts.each { |post| unscoped.find_or_create_by!(post:, active_date: date) }
      end
    end
  end

  # 今の現場の配置場所(呼んだ側の絞り込みを引き継がないよう、現場で絞り直す)
  def self.site_posts = Post.unscoped.where(site_id: Current.site.id)

  # まだ決めていない日に「必要」にする配置場所: 基本の配置場所と、基本のローテーションに入っている配置場所
  # (前に例外専用だった配置場所は入れない。Post.base_posts と同じ)
  # 基本(基本の配置場所か、基本のローテーションの中)になっている配置場所か。
  # PostsController が、保存の前後で比べて「新しく基本になった」ときだけ決めた日に足すのに使う
  def self.base_post?(post_id) = Current.site.present? && daily_base_post_ids.include?(post_id)

  def self.daily_base_post_ids
    group_names = RotationGroup.unscoped.base_rotations.where(site_id: Current.site.id).pluck(:name)
    in_base_groups = site_posts.where(rotation_type: "multi_post", rotation_group_code: group_names, exception_only: false)
    (site_posts.base_posts.ids + (group_names.empty? ? [] : in_base_groups.ids)).uniq.sort
  end

  def self.write_base_posts!(date)
    return if decided_on?(date)

    post_ids = daily_base_post_ids
    return if post_ids.empty?

    transaction(requires_new: true) do
      # 確かめてから書くまでに、ほかの画面が決めていたら書かない
      next if decided_on?(date)

      WorkDay.mark_posts_decided!(date)
      post_ids.each { |post_id| unscoped.find_or_create_by!(post_id:, active_date: date) }
    end
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    # 同時に開いたほかの画面が先に書いた。そちらの内容を使う(次に読むときにもう一度確かめる)
    :retry
  end
  private_class_method :site_posts, :daily_base_post_ids, :write_base_posts!
end
