# 班ごとの時間割(交代・休憩)を作る。班のメンバーが、ローテーション順(巡回順序)どおりに
# 配置場所と休憩を順番に回る(班をまたいで休憩回しを共有する班・「配置場所は固定」の班は SharedReliefScheduler)。
# ここで回すのは、現場の設定(Site#shared_relief)が「ローテーションごと・配置場所ごとに付ける」の日の班と、標準(現場全体)の日でも
# コマの刻みがほかとそろわず休憩回しを共有できない班・交代ありの配置(SharedReliefScheduler の先頭の「休憩回しの範囲」)。
#
# ■ 資格が要る配置場所(班の中だけで回す時間割。place_qualified!)
# 順番どおりに回すだけだと、交代で資格の無い人が資格の要る配置場所に入る。コマごとに、同じコマの資格者と入れ替える
# (SharedReliefScheduler#satisfy_qualifications! と同じ考え方)。
# - まず、資格の要らない配置場所(または資格者が余っている配置場所)で働いている資格者と入れ替える
# - 次に、休憩中の資格者と入れ替える。ただし、その資格者の1日の休憩が、入れ替える相手より多いときだけ
#   (入れ替えても、班の中の休憩のいちばん多い人と少ない人の差は広がらない)
# - 資格者がローテーション順で続いて並ぶと同じコマに休憩へ入るので、資格者は休憩の位置に合わせて間をあけて並べる
#   (資格の種類ごとにも間をあける。spread_qualified)
# - 資格者が1人しかいなくても、その人の休憩は回す(休憩0分にしない)。その休憩のあいだは、資格の要る配置場所に
#   資格の無い人が入ってよい(警備の現場では、資格者が現場にいれば休憩はできる、というユーザーの決め)。
#   そのコマは時間割の画面で知らせる(QualificationShortageBook。責任者の画面だけ)
# - 例外配置で決めたコマは動かさない。NGペアが同じ配置場所になる入れ替えはしない。固定配置は入れ替えない
# ■ 例外配置で人が抜けた元の配置場所(ScheduleOverride の先頭の fill_original)
# 「埋める」と決めた例外だけ、同じコマで休憩中の人を1人入れる(fill_vacated!)。既定・「空けたまま」は今までどおり空く。
#
# 別の業種で「資格者が休憩中でも、資格の要る配置場所を資格の無い人にしない(空けない)」という要望が出たら、
# 現場ごとの設定を足す(今は足さない)。
class RotationScheduleGenerator
  # date: 時間割を作る日付。コマ・例外配置・メンバーはこの日付の分だけを
  # 読み書きし、他の日付の時間割には触れない。
  def initialize(rotation_group, date: Current.work_date, assignments: nil)
    @group = rotation_group
    @date = date
    @staffs = rotation_group.staffs_on(date).to_a
    @posts = rotation_group.posts.to_a
    @score_book = ScoreBook.new(@staffs, date)

    # ★ 修正: assignments(session[:assignments])は自動配置画面での一括配置時の
    # 「全ポスト分」の生データで、update_settings/update_time_slot/add_staffなど
    # 単一グループだけを再生成する経路にもそのまま渡されている。
    # build_cluster_dataの補充プール判定(already_assigned_ids)はassignments全体
    # から「割当て済みスタッフ」を拾ってしまうため、このグループとは無関係な
    # 他ポストへの(古い/別グループの)割当てにたまたま名前が載っているだけで、
    # このグループの担当ポストにも補充プールにも入れず、スタッフが1コマも
    # 割り当てられないまま脱落する不具合があった(未配属メンバーをグループへ
    # ドラッグ&ドロップで追加した際に、追加した本人の名前が消えて見えた)。
    # このグループ自身の担当ポストに関する分だけに絞り込む。
    post_ids = @posts.map(&:id)
    @assignments = (assignments || {}).select { |post_id, _| post_ids.include?(post_id.to_s.to_i) }

    # 基本は巡回順序通りだが、特定のスタッフ・時間帯だけ例外の配置場所に
    # したい場合に使う永続的な例外ルール（ScheduleOverride）。
    # スタッフID・時間帯(勤務日の0時からの分。夜勤の翌日のコマは翌日の分)で引けるようにしておく。
    @overrides = rotation_group.overrides_on(date).each_with_object({}) do |o, h|
      h[[ o.staff_id, o.start_minute ]] = o
    end
  end

  def call
    # 休憩回しを班をまたいで共有した日は、共有した班ごと作り直す
    return SharedReliefScheduler.regenerate!(@group, @date) if SharedReliefScheduler.shared_on?(@group, @date)
    return false if @staffs.empty? || @posts.empty?
    # 「配置場所は固定」の班は、持ち場の人を動かさずに休憩回しの人だけで休憩を回す(SharedReliefScheduler の先頭)
    return stay_in_place if @group.stays_put?

    ScheduleSlot.transaction do
      @group.slots_on(@date).destroy_all
      generate_all_slots
    end
    true
  end

  # 🆕 全ポストを rotation_group_code（無い場合はポスト単位）でグループ分けし、
  # コードごとに独立した RotationGroup へ、それぞれ独立して時間割を作り直す。
  # 既に同名のグループがあれば、その時間設定（交代時間・始業/終業時刻・例外
  # ルール）はそのまま維持したまま、担当ポスト・担当スタッフと時間割だけを
  # 最新の内容で作り直す（無ければ既定値で新規作成）。
  # 自動配置画面での「一括生成」から呼び出される想定。
  # 戻り値: [{ group:, success: }, ...]
  # standby: 自動配置画面で、待機の人を手で班に決めた分({ "班のID" => [スタッフID, ...] }、cluster_id を参照)
  def self.call_grouped_by_code(date: Current.work_date, assignments: nil, standby: {})
    # 🆕 「登録済みのポスト」ではなく「本日必要として有効化されているポスト」
    # だけを対象にする(Staff.attending_on と同じ考え方)
    posts = Post.for_rotation.active_on(date).includes(:post_activations).to_a
    # 自動配置は本日出勤しているスタッフだけで構成しているため、時間割生成の
    # 補充・余剰要員プールも同じ母集団に揃える(そうしないと欠勤者が
    # 「必須人数を満たすための補充」や「休憩要員」として紛れ込んでしまう)
    staffs = Staff.attending_on(date).to_a

    if posts.empty? || staffs.empty?
      # ★ 追加: 本日必要なポスト/出勤スタッフが1件も無い場合でも、掃除だけは
      # 必ず行う。ここで早期returnしてしまうと、前日まで有効だったポストを
      # 「本日不要」に切り替えた結果アクティブなポストが0件になったケースで、
      # 前回のグループ・時間割が一切消えずに残ってしまっていた。
      protected_group_ids = protect_dormant_post_groups!(Post.for_rotation.to_a)
      clear_shared_relief!(protected_group_ids, date)
      clear_schedule_on!(protected_group_ids, date)
      unlink_stale_post_group_memberships(Post.for_rotation.to_a, protected_group_ids, from_date: date)
      return []
    end

    score_book = ScoreBook.new(staffs, date)
    # 余った人はまだ配らずに持っておき、休憩回しを共有する班が決まってから配る
    # 休憩回しを共有する班では、待機の人は班をまたいで回るので、手で決めた班は使わない
    # (「配置場所は固定」の班も、休憩回しの人をまとまりで回すので同じ)
    shared_ids = shared_cluster_ids(posts, date)
    standby = (standby || {}).reject { |cluster, _| shared_ids.include?(cluster) }
    cluster_data, surplus = build_cluster_data(posts, staffs, assignments || {}, score_book:, date:, hold_surplus: true, standby:)

    groups = cluster_data.to_h do |key, data|
      rotation_group = find_or_create_group_for_cluster(key, data)
      rotation_group.post_ids = data[:posts].map(&:id)
      # ★ 追加: 一括生成は「新しい時間割を作成する」操作なので、前回の時間割に
      # 差し込んだ例外配置（ScheduleOverride）は持ち越さず、まずは通常の巡回
      # 順序だけの時間割を作る。例外が必要なら、新しい時間割に対して改めて
      # 設定し直してもらう（そこから先の個別の調整＝update_settingsや
      # add_staffなどでの再生成では、設定し直した例外は引き続き維持される）。
      rotation_group.overrides_on(date).destroy_all
      [ key, rotation_group ]
    end

    # 休憩回しを共有するまとまり(固定配置でなく、コマの刻みが同じ班・交代ありの配置どうし。
    # 刻みごとに別のまとまり。SharedReliefScheduler の先頭)。共有する班には余った人を足さず、「休憩回し」の人にする
    shared_bundles = SharedReliefScheduler.shared_bundles(groups.values.uniq, date)
    shared_key_bundles = shared_bundles.map { |bundle| groups.select { |_, group| bundle.include?(group) }.keys }
    shared_keys = shared_key_bundles.flatten(1)
    # 「配置場所は固定」の班は、コマの刻みがそろう班どうしで休憩回しの人を共有する(現場の設定に関係なく)
    stay_bundles = SharedReliefScheduler.stay_bundles(groups.values.uniq, date)
    stay_key_bundles = stay_bundles.map { |bundle| groups.select { |_, group| bundle.include?(group) }.keys }
    relievers, stay_relievers = distribute_relievers!(cluster_data, surplus, shared_bundles: shared_key_bundles, stay_bundles: stay_key_bundles)
    clear_shared_relief!(groups.values.map(&:id), date)

    results = cluster_data.filter_map do |key, data|
      rotation_group = groups[key]
      rotation_group.set_staffs_on!(date, data[:staffs].map(&:id))
      next if shared_keys.include?(key) || stay_key_bundles.flatten(1).include?(key)

      { group: rotation_group, success: new(rotation_group, date: date).call }
    end

    shared_bundles.zip(shared_key_bundles, relievers).each do |bundle, keys, bundle_relievers|
      regulars = keys.to_h { |key| [ groups[key].id, cluster_data[key][:staffs] ] }
      success = SharedReliefScheduler.new(bundle, regulars:, relievers: bundle_relievers, date:).call
      results.concat(bundle.map { |group| { group:, success: } })
    end

    homes = homes_from(assignments || {})
    stay_bundles.zip(stay_key_bundles, stay_relievers).each do |bundle, keys, bundle_relievers|
      regulars = keys.to_h { |key| [ groups[key].id, cluster_data[key][:staffs] ] }
      success = SharedReliefScheduler.new(bundle, regulars:, relievers: bundle_relievers, date:, stay: true, homes:).call
      results.concat(bundle.map { |group| { group:, success: } })
    end

    # ★ 追加: 本日「不要」なポストも、現在選択しているグループ自体の存在・
    # 所属は維持する(本日の必要/不要とグループへの所属設定は別の関心事の
    # ため)。これをしないと、配置場所一覧(候補グループ表示)には出ている
    # のに、本日たまたま不要なだけで一時的に空になったグループが下の
    # 掃除処理で削除されてしまい、ローテーショングループ一覧には出てこない
    # ……という表示の食い違いが起きる。
    dormant_posts = Post.for_rotation.where.not(id: posts.map(&:id)).to_a
    protected_group_ids = protect_dormant_post_groups!(dormant_posts)

    # ★ 修正: 保護したグループのうち、今回の生成対象にならなかったもの
    # (＝担当ポストがすべてこの日「不要」なグループ)は、この日付の時間割を
    # 空にする。残しておくと、時間割作成後に配置場所を「不要」へ減らして
    # 作り直しても、前回のコマが残ってその配置場所が時間割に出続けてしまう。
    clear_schedule_on!(protected_group_ids - results.map { |r| r[:group].id }, date)

    # ★ 修正: ここは today(本日必要な)posts ではなく、for_rotation の全ポストを
    # 渡す。本日「不要」に切り替えたポストは今回のクラスタ分けに含まれない
    # ため、そのポストの担当グループ・古いコマを掃除する対象にもならず、
    # 前回有効だった頃のグループ・時間割が消えずに残ってしまうのを防ぐ
    # (ただし上のprotected_group_idsに含まれる、選択中のグループ自体は除く)。
    unlink_stale_post_group_memberships(Post.for_rotation.to_a, (results.map { |r| r[:group].id } + protected_group_ids).uniq, from_date: date)

    results
  end

  # 本日「不要」なポストでも、現在選択中のグループ自体は作成・維持する
  # (無ければ既定値で新規作成、既存なら種別とメンバーシップだけ同期)。
  # 戻り値: 保護対象のRotationGroup IDの配列
  def self.protect_dormant_post_groups!(dormant_posts)
    dormant_posts.filter_map { |post| RotationGroup.for_post!(post)&.id }.uniq
  end

  # 指定グループの、その日付のコマ・例外配置・メンバーだけを消す
  # (グループ自体と他の日付の時間割は残す)
  def self.clear_schedule_on!(group_ids, date)
    return if group_ids.empty?

    ScheduleSlot.where(rotation_group_id: group_ids, work_date: date).destroy_all
    ScheduleOverride.where(rotation_group_id: group_ids, work_date: date).destroy_all
    RotationGroupStaff.where(rotation_group_id: group_ids, work_date: date).destroy_all
  end

  # ★ 追加: あるポストの rotation_type / rotation_group_code を変更して
  # 別のクラスタに移した場合（例: 交代ありの配置→循環グループへ変更）、そのポストが
  # 以前所属していた RotationGroup にはリンクと古い ScheduleSlot が残ったまま
  # になり、新旧どちらのグループの時間割にもそのポストが重複して表示されて
  # しまっていた。今回のクラスタ分けで確定した所属先(current_group_ids)以外に
  # 残っている古いリンク・古いコマを掃除する。
  #
  # ★ 修正: 古いコマの掃除は from_date の日だけにする。過去の日付の時間割は
  # 記録として残す(表示側は、その日のコマに載っている配置場所も含めて表示する)。
  # 循環グループに入っている配置場所を日によって単独で使えるので、その日の
  # 使い方で、ほかの日にすでに作った時間割を消してはいけない。
  def self.unlink_stale_post_group_memberships(posts, current_group_ids, from_date: Current.work_date)
    stale_links = RotationGroupPost
      .where(post_id: posts.map(&:id))
      .where.not(rotation_group_id: current_group_ids)
      .to_a
    return if stale_links.empty?

    affected_group_ids = stale_links.map(&:rotation_group_id).uniq

    stale_links.each do |stale_link|
      stale_link.rotation_group.schedule_slots.where(post_id: stale_link.post_id, work_date: from_date).destroy_all
      stale_link.rotation_group.post_ids -= [ stale_link.post_id ]
    end

    # 担当ポストが1つも残らなくなったグループ(＝全ポストが他クラスタへ
    # 移った結果、空になったグループ)は削除する。ただし循環パターン
    # (multi_post)は、他のパターンへ切り替えて今日は使われていないだけで、
    # 交代時間・巡回順序などの設定ごと消してしまうと別の日に同じパターンへ
    # 戻すときに作り直しが必要になる。パターン同士は独立しており、今は
    # 空でも定義としては残り続けるべきなので削除しない(交代ありの配置・固定配置の
    # 専用グループは、そのポスト1つと一体の存在で独立した「パターン」では
    # ないため、従来通り空になれば削除する)。
    # (この時点で空になったのは、まさに今回の掃除で全ポストを外したグループ
    # のみ＝ affected_group_ids に限定しているので、元々ポスト0件だった
    # 無関係な手動作成グループを誤って消すことはない)
    RotationGroup.where(id: affected_group_ids).find_each do |group|
      next unless group.posts.empty?

      # ★ 修正: 担当ポストが無くなったグループに残った休憩・待機のコマ
      # (post_idを持たない)も、from_date の分は消す。ほかの日付の
      # 時間割(コマ)が残っているグループは、記録を消さないよう削除しない。
      group.schedule_slots.where(work_date: from_date).destroy_all
      group.destroy if !group.multi_post? && !group.schedule_slots.exists?
    end
  end

  class << self
    # posts/staffs/assignments から、rotation_group_code（無い場合はポスト単位）
    # ごとの「担当ポスト・担当スタッフ（必須人数充足＋余剰の均等分配込み）」を計算する
    # 班を文字で表す(自動配置画面で待機の人を班に決めて保存するときに使う)
    def cluster_id(key) = key.join(":")

    # その日に休憩回しを共有する班の cluster_id(現場の設定が「ローテーションごと・配置場所ごとに付ける」なら空)。
    # 「配置場所は固定」の班も入れる(休憩回しの人は特定の班に入らない)
    def shared_cluster_ids(posts, date)
      groups = posts.group_by { |post| group_key_for(post, date) }.to_h do |key, group_posts|
        [ key, RotationGroup.find_by(name: key.first == "multi_post" ? key.last : group_posts.first.name) ]
      end.compact
      shared = SharedReliefScheduler.shared_groups(groups.values.compact, date)
      groups.select { |_, group| shared.include?(group) || group.stays_put? }.keys.map { |key| cluster_id(key) }
    end

    # 自動配置の結果から、持ち場の人が入る配置場所({ スタッフID => 配置場所ID })。
    # 「配置場所は固定」の班で、持ち場の人をその配置場所に置くために使う
    def homes_from(assignments)
      assignments.each_with_object({}) do |(post_id, ids), homes|
        Array(ids).each { |id| homes[id.to_i] ||= post_id.to_s.to_i }
      end
    end

    # hold_surplus: true なら、余った人を班に配らずに [cluster_data, 余った人] を返す
    # standby: 待機の人を手で班に決めた分。その班に先に入れ、残りの人だけを自動で振り分ける
    def build_cluster_data(posts, staffs, assignments, score_book: ScoreBook.new(staffs), date: Current.work_date, hold_surplus: false, standby: {})
      post_groups = posts.group_by { |p| group_key_for(p, date) }

      already_assigned_ids = assignments.values.flatten.map(&:to_i).uniq
      unassigned_staffs = staffs.reject { |s| already_assigned_ids.include?(s.id) }

      cluster_data = {}
      post_groups.each do |key, group_posts|
        assigned = group_posts.flat_map { |p| assignments[p.id.to_s] || assignments[p.id] || [] }.map(&:to_i).uniq
        group_staffs = staffs.select { |s| assigned.include?(s.id) }
        req_count = group_posts.sum { |p| p.required_count.presence || 1 }

        cluster_data[key] = {
          posts: group_posts,
          staffs: group_staffs,
          required_count: req_count,
          type: group_posts.first.rotation_type_on(date).presence || "multi_post",
          # 循環グループに入っている配置場所を、この日は交代ありの配置として使う
          solo: group_posts.first.solo_on?(date)
        }
      end

      # 手で班に決めた待機の人を、その班に入れる(固定配置には休憩要員を入れない)
      cluster_data.each do |key, data|
        next if data[:type] == "fixed"

        pinned_ids = Array((standby || {})[cluster_id(key)]).map(&:to_i)
        pinned = unassigned_staffs.select { |s| pinned_ids.include?(s.id) }
        data[:staffs].concat(pinned)
        unassigned_staffs -= pinned
      end

      # Step 1: 各グループの「最低必要人数」を満たすようプールから補充。
      # 重要な配置場所を含む班を先に埋める(D 以外の人を、ほかの班に先に使われないように)
      cluster_data.values.sort_by.with_index { |data, i| [ data[:posts].any?(&:important?) ? 0 : 1, i ] }.each do |data|
        missing_count = data[:required_count] - data[:staffs].size
        next unless missing_count > 0 && unassigned_staffs.any?

        # 重要な配置場所を含む班へは、D(要注意人物)の人を後回しにする(ほかにいなければ入れる)
        important = data[:posts].any?(&:important?)
        sorted_pool = unassigned_staffs.sort_by { |s| [ important && s.caution? ? 1 : 0, *score_book.sort_key(s) ] }
        added = sorted_pool.shift(missing_count)
        data[:staffs].concat(added)
        added.each { |s| unassigned_staffs.delete(s) }
      end

      return [ cluster_data, unassigned_staffs ] if hold_surplus

      distribute_surplus!(cluster_data, unassigned_staffs)
      cluster_data
    end

    # Step 2: 残った余剰メンバーを各グループへ「均等」に休憩回し要員として分配する。
    # 「人数 ÷ 必要人数」がいちばん小さい所へ1人ずつ足す(休憩の割合 (人数 − 必要人数) ÷ 人数 がなるべくそろう)。
    # ★ 追加: 固定配置(fixed)は終日同じ顔ぶれで固定するタイプで、休憩要員を
    # 回す仕組みが無い(role_idxが常にstaff_idx固定＝待機要員が一日中待機の
    # ままになるだけ)。分配先の候補から外し、必要人数ぶんだけで完結させる。
    # 休憩要員は交代で班の持ち場に入るので、評価 D(要注意人物)の人は、重要な配置場所の
    # ない班へ先に回す(どの班にも重要な配置場所があるときは、ほかの人と同じに回す)。
    def distribute_surplus!(cluster_data, surplus)
      distribute_relievers!(cluster_data, surplus)
    end

    # distribute_surplus! と同じ振り分けで、休憩回しを共有するまとまり(shared_bundles: [[班のキー, ...], ...]。
    # コマの刻みごと)と「配置場所は固定」のまとまり(stay_bundles: [[班のキー, ...], ...])も、
    # 1つずつのまとまりとして数える。そこへ回った人は班に足さずに、そのまとまりの休憩回しにする。
    # 戻り値: [[共有するまとまりごとの休憩回しの人, ...], [「配置場所は固定」のまとまりごとの休憩回しの人, ...]]
    # 「配置場所は固定」の班の重要な配置場所は、持ち場の人が動かないので、休憩回しの人が入るのと同じく
    # まとまりに重要な配置場所があれば D の人を後回しにする。
    # まとまりに資格が要る配置場所があれば、その資格を持つ人を先にそのまとまりの休憩回しにする
    # (資格ごとに1人。大きいまとまりから。自動配置が待機に残した資格者がここで入る。StaffAllocator の先頭)
    # 班の中だけで回す班に資格が要る配置場所があれば、その班へ回すときに資格者を先に選ぶ(qualified_stand_in。
    # 班ごとの人数は変えず、だれを回すかだけ変える)
    # qualifications: 資格の決まりと資格の帳面(qualification_context)。何度も試す呼び出し側(RestForecast)は1回だけ作って渡す
    def distribute_relievers!(cluster_data, surplus, shared_bundles: [], stay_bundles: [], qualifications: nil)
      surplus = surplus.dup
      qualifications ||= qualification_context(cluster_data.values.flat_map { |data| data[:posts] }, cluster_data.values.flat_map { |data| data[:staffs] } + surplus)
      stay_relievers = stay_bundles.map { |keys| take_qualified_relievers!(cluster_data.values_at(*keys).compact, surplus, qualifications) }
      relievers = shared_bundles.map { [] }
      pooled_keys = shared_bundles.flatten(1) + stay_bundles.flatten(1)
      units = cluster_data.reject { |key, data| data[:type] == "fixed" || pooled_keys.include?(key) }.values
        .map { |data| { data:, size: -> { data[:staffs].size }, required: data[:required_count], important: data[:posts].any?(&:important?) } }
      shared_bundles.each_with_index do |keys, i|
        bundle_data = cluster_data.values_at(*keys).compact
        next if bundle_data.empty?

        units << { data: nil, into: relievers[i], size: -> { bundle_data.sum { |d| d[:staffs].size } + relievers[i].size },
                   required: bundle_data.sum { |d| d[:required_count] }, important: bundle_data.any? { |d| d[:posts].any?(&:important?) } }
      end
      stay_bundles.each_with_index do |keys, i|
        bundle_data = cluster_data.values_at(*keys).compact
        next if bundle_data.empty?

        units << { data: nil, into: stay_relievers[i], size: -> { bundle_data.sum { |d| d[:staffs].size } + stay_relievers[i].size },
                   required: bundle_data.sum { |d| d[:required_count] }, important: bundle_data.any? { |d| d[:posts].any?(&:important?) } }
      end

      while surplus.any?
        staff = surplus.shift
        choices = units
        if staff.caution? && units.any? { |unit| !unit[:important] }
          choices = units.reject { |unit| unit[:important] }
        end
        target = choices.min_by { |unit| unit[:size].call.to_f / [ unit[:required], 1 ].max }
        break unless target

        # 資格が要る配置場所の班で、資格者が足りなければ、この人の代わりに余った人の中の資格者を回す(人数の振り分けは変えない)
        if target[:data] && (holder = qualified_stand_in(target, staff, surplus, qualifications))
          surplus.delete(holder)
          surplus.unshift(staff)
          staff = holder
        end
        target[:data] ? target[:data][:staffs] << staff : target[:into] << staff
      end
      [ relievers, stay_relievers ]
    end

    # 班の中だけで回す班に資格が要る配置場所があり、その資格の資格者が「席の数 + 1人」(1人が休んでも資格の要る
    # 配置場所に資格者が残る人数)に足りないとき、次に回す人(staff)が資格者でなければ、余った人の中から代わりの資格者を選ぶ
    # (重要な配置場所のある班へは D の人を選ばない)。代わりがいなければ nil
    def qualified_stand_in(unit, staff, surplus, qualifications)
      requirements = qualifications.requirements.values_at(*unit[:data][:posts].map(&:id)).compact.flatten
      return if requirements.empty?

      book = qualifications.book
      requirements.group_by(&:qualification_id).each do |qid, reqs|
        have = unit[:data][:staffs].count { |member| book.qualified?(member, qid) }
        next if have >= reqs.sum(&:required_count) + 1 || book.qualified?(staff, qid)

        holder = surplus.find { |other| book.qualified?(other, qid) && !(unit[:important] && other.caution?) }
        return holder if holder
      end
      nil
    end

    # まとまりの配置場所に要る資格ごとに、その資格を持つ人を余った人(surplus)から1人ずつ取り出す。
    # 1人で残りの資格をいちばん多く持つ人から取る
    def take_qualified_relievers!(bundle_data, surplus, qualifications)
      posts = bundle_data.flat_map { |data| data[:posts] }
      needed = qualifications.requirements.values_at(*posts.map(&:id)).compact.flatten.map(&:qualification_id).uniq
      taken = []
      return taken if needed.empty? || surplus.empty?

      book = qualifications.book
      loop do
        holder = surplus.max_by { |staff| needed.count { |qid| book.qualified?(staff, qid) } }
        break if holder.nil? || needed.none? { |qid| book.qualified?(holder, qid) }

        taken << surplus.delete(holder)
        needed.reject! { |qid| book.qualified?(holder, qid) }
        break if needed.empty?
      end
      taken
    end

    # 余った人の振り分け(distribute_relievers!)で使う、資格の決まり({ 配置場所ID => [決まり] })と資格の帳面。
    # 資格の要る配置場所が無ければ、帳面は読まない(空の帳面)
    QualificationContext = Data.define(:requirements, :book)
    def qualification_context(posts, staffs)
      requirements = QualificationBook.requirements_by_post(posts.map(&:id).uniq)
      QualificationContext.new(requirements:, book: QualificationBook.new(requirements.empty? ? [] : staffs))
    end

    # その日の休憩回しの共有の記録を消す(一括生成で作り直す前に、古い共有で作り直さないように)
    def clear_shared_relief!(group_ids, date)
      site_id = RotationGroup.unscoped.where(id: group_ids).pick(:site_id)
      SharedReliefScheduler.save!(site_id, date, {}) if site_id
    end

    # その日の使い方で分ける。循環グループに入っていても、単独で使う日はその配置場所だけで回す
    def group_key_for(post, date = Current.work_date)
      type = post.rotation_type_on(date).presence || "multi_post"
      code = post.cycle_code_on(date)

      case type
      when "multi_post"
        [ type, code || "SINGLE_POST_#{post.id}" ]
      else
        [ type, "SINGLE_POST_#{post.id}" ]
      end
    end

    # クラスタに対応する RotationGroup を見つける（無ければ既定値で新規作成）。
    # 名前は multi_post グループなら rotation_group_code、単独ポストならその
    # ポスト名を使う。
    # クラスタ内の各ポストはgroup_key_for(post)で同じキーに属している
    # (=rotation_type/rotation_group_codeが揃っている)ので、代表の1件
    # (先頭)からRotationGroup.for_post!で所属先を解決できる。
    def find_or_create_group_for_cluster(_key, data)
      RotationGroup.for_post!(data[:posts].first, solo: data[:solo])
    end
  end

  # この班のコマの刻み([[開始, 終了], ...])
  def time_slots = calculate_time_slots

  private

  # 「配置場所は固定」の班を、この班だけで作る(一括生成以外で初めて作るとき・回り方を変えたとき)。
  # 班のメンバーのうち、自動配置で入った配置場所のある人はそこへ、ほかの人は空いた席へ置き、
  # 席より多い人を休憩回しにする
  def stay_in_place
    assignments = @assignments.presence || (WorkDay.find_by(date: @date)&.assignments || {}).select { |post_id, _| @posts.map(&:id).include?(post_id.to_s.to_i) }
    staffs = @staffs.sort_by { |staff| @score_book.sort_key(staff) }
    SharedReliefScheduler.new([ @group ], regulars: { @group.id => staffs }, relievers: [], date: @date, stay: true,
                              homes: self.class.homes_from(assignments)).call
  end

  def generate_all_slots
    time_slots = calculate_time_slots
    return if time_slots.empty?

    cluster_data = self.class.build_cluster_data(@posts, @staffs, @assignments, score_book: @score_book)

    cluster_data.each_value do |data|
      create_slots_for_group(data[:type], data[:posts], data[:staffs], time_slots)
    end
  end

  # ★ 追加: グループに保存された巡回順序(rotation_sequence)があれば、それに
  # 沿って役割配列(勤務枠)を組み立てる。「ポストA→ポストB→休憩→ポストC」の
  # ように、休憩を任意の位置に挟んだ並びを指定できる。必要人数が2以上の
  # ポストは、そのポストの位置に必要人数分だけ連続で並ぶ。
  # 並び順が未設定、またはこのクラスタのポストと一致しない項目しか無い
  # 場合は、従来通り posts の登録順×必要人数で自動的に並べる
  # (normalized_sequence_itemsが常にその形にフォールバックしてくれる)。
  def build_role_sequence(posts)
    posts_by_id = posts.index_by(&:id)

    @group.normalized_sequence_items(posts).each_with_object([]) do |item, role_sequence|
      if item["type"] == "rest"
        role_sequence << { type: :rest, post: nil }
      else
        post = posts_by_id[item["post_id"]]
        next unless post

        req = post.required_count.presence || 1
        req.times { role_sequence << { type: :duty, post: post } }
      end
    end
  end

  def create_slots_for_group(type, posts, staffs, time_slots)
    return if staffs.empty?

    # 評価が高い順に並べておく（表示・ローテーションの基準化）
    staffs = staffs.sort_by { |s| @score_book.sort_key(s) }

    # 役割配列（勤務枠 ＋ 余剰休憩枠）の構築
    role_sequence = build_role_sequence(posts)

    if type == "fixed"
      # ★ 追加: 固定配置には待機/休憩要員を割り当てない。必要人数を超える
      # 分がもし紛れ込んでいても、このグループの時間割には含めない
      # (build_cluster_dataのStep2で固定配置には余剰を回さないようにして
      # いるため、通常はここで削られることはない想定)
      staffs = staffs.first(role_sequence.size)
    else
      # 余った人数ぶんの休憩を末尾に足す。余りが1人でも休憩にする(班をまたいで共有する班と同じ)。
      # 待機にしたいコマは、責任者が時間割の名札の ✎ から「待機にする」で変える(ScheduleOverride の standby)
      surplus_count = staffs.size - role_sequence.size
      surplus_count.times { role_sequence << { type: :rest, post: nil } }
    end

    total_roles = role_sequence.size
    staffs = spread_qualified(staffs, posts, role_sequence, time_slots.size) unless type == "fixed"

    # 時間コマごとに循環（ローテーション）
    # ★ 修正: 以前は (staff_idx - slot_idx) で、時間経過とともに個々のスタッフが
    # role_sequence を「逆順」にたどってしまっていた(並び順を自由に設定できな
    # かった頃は見た目上どちら向きでも支障がなかったが、巡回順序を明示的に
    # 設定できるようにした今、「ポストA→ポストB→休憩→ポストC」と設定したら
    # 各スタッフが実際にその順番で回ってくる必要がある)。(slot_idx - staff_idx)
    # にすることで、時間が進むほどrole_sequenceを設定した順に前進するようにする。
    # コマごとの、ローテーション順どおりの役割(例外配置で決めた人は pinned)
    planned = time_slots.each_with_index.map do |(start_time, _), slot_idx|
      roles = {}  # スタッフ => このコマの役割
      pinned = Set.new # 例外配置で決めた人(資格者の入れ替えでも動かさない)
      vacated = [] # 例外配置で人が抜け、「埋める」と決めた元の配置場所の役割(fill_vacated!)
      staffs.each_with_index do |staff, staff_idx|
        override = @overrides[[ staff.id, ShiftClock.slot_minute(start_time) ]]
        role_idx = (type == "fixed") ? staff_idx : (slot_idx - staff_idx) % total_roles
        base_role = role_sequence[role_idx] || { type: :rest, post: nil }

        if override
          # 例外配置：このスタッフ・この時間帯だけは巡回順序を無視して固定
          # (slot_typeがrestなら配置場所を持たない休憩固定になる)
          roles[staff] = { type: override.slot_type.to_sym, post: override.post }
          pinned << staff
          if override.fill_original? && base_role[:type] == :duty && base_role[:post]&.id != override.post_id
            vacated << base_role
          end
        else
          roles[staff] = base_role
        end
      end
      [ roles, pinned, vacated ]
    end

    # 1日の休憩のコマ数の見込み。資格者の入れ替え(place_qualified!)で休憩を移すときに、
    # 1日の休憩が多い人からだけ移す(資格者の休憩を取り上げない・休憩を偏らせない)
    day_rests = Hash.new(0)
    planned.each { |roles, _| roles.each { |staff, role| day_rests[staff.id] += 1 unless role[:type] == :duty } }

    rows = []
    time_slots.each_with_index do |(start_time, end_time), slot_idx|
      roles, pinned, vacated = planned[slot_idx]
      fill_vacated!(roles, pinned, vacated, day_rests)
      # 固定配置は交代しないので入れ替えない(人の顔ぶれは自動配置で資格者を入れてある)
      place_qualified!(roles, pinned, day_rests) unless type == "fixed"

      roles.each { |staff, role| rows << slot_attributes(staff, role[:post], start_time, end_time, role[:type]) }
    end
    # コマはまとめて書く(ScheduleSlot.insert_built!)
    ScheduleSlot.insert_built!(rows.compact)
  end

  # 例外配置で人が抜け、「埋める」と決めた(ScheduleOverride#fill_original?)元の配置場所へ、同じコマで休憩中の人を1人入れる。
  # 選び方: 例外配置で決めた人は動かさない。その配置場所にいる人と NGペアの人は入れない。
  # 1日の休憩が1コマしかない人は入れない(ただ1回の休憩を取り上げない)。
  # 資格が要る配置場所なら資格者を先に、同じなら1日の休憩が多い人から(休憩を偏らせない)。入れたら1日の休憩の数も1つ減らす。
  # 入れる人がいなければ空いたまま(時間割の表では「空き」と出る)。「埋める」と決めていない例外(nil・空けたまま)では何もしない(今までどおり空く)
  def fill_vacated!(roles, pinned, vacated, day_rests)
    vacated.each do |role|
      post = role[:post]
      others = roles.select { |_, other| other[:type] == :duty && other[:post]&.id == post.id }.keys
      # 1日でただ1回の休憩は取り上げない(1日の休憩が2コマ以上の人だけ。place_qualified! の休憩の差を広げない決まりとそろえる)
      candidates = roles.keys.select do |staff|
        !pinned.include?(staff) && roles[staff][:type] != :duty && day_rests[staff.id] >= 2 &&
          others.none? { |other| ng_pairs.include?([ staff.id, other.id ]) }
      end
      reqs = qualification_requirements.fetch(post.id, [])
      filler = candidates.min_by do |staff|
        [ reqs.all? { |req| qualification_book.qualified?(staff, req.qualification_id) } ? 0 : 1, -day_rests[staff.id], staff.id ]
      end
      next unless filler

      roles[filler] = role
      day_rests[filler.id] -= 1
    end
  end

  # 資格が要る配置場所の資格を持つ人を、ローテーション順の上で間をあけて並べる
  # (資格者どうしが同じコマに休憩へ入って、資格の要る配置場所に資格者がいなくなるのを減らす)。
  # 休憩の位置(role_sequence)とコマの数から、「働いている資格者が資格の要る席の数より少ないコマ」の数を資格ごとに数え、
  # それが少なくなる並びを選ぶ。資格が複数あれば資格ごとに数えるので、資格の種類ごとに間があく。
  # 始めは資格者を(資格の種類ごとに交互に)等間隔に置き、資格者の位置を1人ずつほかの位置と入れ替えて、減る間だけ続ける。
  # 休憩の回数は並びでは変わらない(だれも休憩を減らさない)。資格が要る配置場所の無い班は、並びを変えない
  def spread_qualified(staffs, posts, role_sequence, slot_count)
    reqs = qualification_requirements.values_at(*posts.map(&:id)).compact.flatten
    return staffs if reqs.empty?

    seats = reqs.group_by(&:qualification_id).transform_values { |list| list.sum(&:required_count) }
    holds = staffs.to_h { |staff| [ staff, seats.keys.select { |qid| qualification_book.qualified?(staff, qid) } ] }
    holders, others = staffs.partition { |staff| holds[staff].any? }
    return staffs if holders.empty? || others.empty? || role_sequence.none? { |role| role[:type] != :duty }

    # 資格の種類ごとに交互に並べてから、等間隔に置く
    by_kind = holders.group_by { |staff| holds[staff] }.values
    holders = by_kind.map(&:size).max.times.flat_map { |i| by_kind.filter_map { |list| list[i] } }
    spots = holders.each_index.map { |i| (i * staffs.size) / holders.size }
    rest = others.dup
    order = staffs.each_index.map { |i| spots.include?(i) ? holders[spots.index(i)] : rest.shift }

    # 並びの位置ごとに、どのコマで働くか(ローテーション順で決まる)を最初に1回だけ数えておき、
    # 並びの良さ(働いている資格者が席より少ないコマの数)は、資格者のいる位置の表を足して出す
    working = role_sequence.map { |role| role[:type] == :duty }
    on_duty_at = staffs.each_index.map { |i| Array.new(slot_count) { |t| working[(t - i) % working.size] ? 1 : 0 } }
    need = seats.to_h { |qid, count| [ qid, [ count, holders.count { |staff| holds[staff].include?(qid) } ].min ] }
    gap = lambda do |list|
      need.sum do |qid, count|
        spots_q = list.each_index.select { |i| holds[list[i]].include?(qid) }
        slot_count.times.sum { |t| [ count - spots_q.sum { |i| on_duty_at[i][t] }, 0 ].max }
      end
    end

    best = gap.(order)
    SPREAD_ROUNDS.times do
      improved = false
      order.each_index do |i|
        next unless holds[order[i]].any?

        order.each_index do |j|
          next if i == j

          trial = order.dup
          trial[i], trial[j] = trial[j], trial[i]
          score = gap.(trial)
          next unless score < best

          order, best, improved = trial, score, true
        end
      end
      break unless improved && best.positive?
    end
    order
  end

  # 資格者の並べ方を探し直す回数の上限(1回で資格者の位置を全部試す。人の多い班でも時間割を作る時間がのびないように)
  SPREAD_ROUNDS = 3

  # 資格が要る配置場所に、このコマで資格者が足りなければ、同じコマのほかの人と入れ替える(決まりはクラスの先頭)。
  # 1. 資格の要らない配置場所(または資格者が余っている配置場所)で働いている資格者と、持ち場ごと入れ替える
  # 2. それでも足りなければ、休憩中の資格者と入れ替える。ただし、その資格者の1日の休憩(day_rests)が、
  #    入れ替える相手より多いときだけ(入れ替えたあとも、資格者の休憩は相手と同じか多い。班の中の休憩の差は広がらない。
  #    資格者が1人でも休憩は回す)。
  #    入れ替えたら、1日の休憩の数も移す
  # 例外配置で決めた人は動かさない。NGペアが同じ配置場所になる入れ替えはしない
  def place_qualified!(roles, pinned, day_rests)
    return if qualification_requirements.empty?

    roles.size.times do
      swap = qualified_swap(roles, pinned, day_rests)
      break unless swap

      a, b = swap
      if roles[a][:type] == :duty && roles[b][:type] != :duty
        day_rests[a.id] += 1
        day_rests[b.id] -= 1
      end
      roles[a], roles[b] = roles[b], roles[a]
    end
  end

  def qualified_swap(roles, pinned, rests)
    shortage = qualification_shortage(roles)
    return if shortage.zero?

    movable = roles.keys.reject { |staff| pinned.include?(staff) }
    short_side = movable.select { |staff| (post = roles[staff][:post]) && roles[staff][:type] == :duty && qualification_requirements.key?(post.id) }
    working = movable.select { |staff| roles[staff][:type] == :duty }
    # 休憩中の人は、1日の休憩が多い人から
    resting = (movable - working).sort_by { |staff| -rests[staff.id] }

    [ [ working, false ], [ resting, true ] ].each do |candidates, from_rest|
      short_side.each do |out|
        candidates.each do |stand_in|
          next if stand_in == out || roles[stand_in][:post]&.id == roles[out][:post].id
          next if from_rest && rests[stand_in.id] <= rests[out.id]

          trial = roles.merge(out => roles[stand_in], stand_in => roles[out])
          next if qualification_shortage(trial) >= shortage
          next if ng_on_post?(trial, out) || ng_on_post?(trial, stand_in)

          return [ out, stand_in ]
        end
      end
    end
    nil
  end

  # このコマで、資格が要る配置場所に足りない資格者の人数の合計。入っている人より多くは数えない
  # (空いた席は資格の話ではないので。QualificationShortageBook と同じ数え方)
  def qualification_shortage(roles)
    people_by_post = roles.select { |_, role| role[:type] == :duty && role[:post] }.group_by { |_, role| role[:post].id }
    people_by_post.sum do |post_id, pairs|
      people = pairs.map(&:first)
      qualification_requirements.fetch(post_id, []).sum do |req|
        have = people.count { |staff| qualification_book.qualified?(staff, req.qualification_id) }
        [ [ req.required_count, people.size ].min - have, 0 ].max
      end
    end
  end

  def ng_on_post?(roles, staff)
    role = roles[staff]
    return false unless role[:type] == :duty && role[:post]

    roles.any? { |other, other_role| other != staff && other_role[:type] == :duty && other_role[:post]&.id == role[:post].id && ng_pairs.include?([ staff.id, other.id ]) }
  end

  def qualification_requirements = @qualification_requirements ||= QualificationBook.requirements_by_post(@posts.map(&:id))
  def qualification_book = @qualification_book ||= QualificationBook.new(@staffs)
  def ng_pairs = @ng_pairs ||= NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set

  def slot_attributes(staff, post, start_time, end_time, slot_type)
    return unless staff

    {
      rotation_group: @group,
      work_date: @date,
      staff: staff,
      post: post,
      start_time: start_time,
      end_time: end_time,
      next_day: ShiftClock.next_day?(start_time),
      slot_type: slot_type
    }
  end

  # この班のコマの刻み。始業から終業まで、基本の交代時間(そのコマだけ交代時間を変えた分は
  # RotationGroupTimeRule の間隔)で区切る。
  # 夜勤(終業が始業以前)は翌日の終業までを区切る(決まりは ShiftClock の先頭)。
  # 例: 22:00〜翌6:00 の60分交代 → 22:00-23:00 … 翌05:00-翌06:00 の8コマ。
  # 仮眠などで長いコマが要るときは、そのコマだけ交代時間を変える(例: 翌02:00 から180分)
  def calculate_time_slots
    slots = []
    group_start = @group.start_time || Time.zone.parse("08:00")
    group_end   = @group.end_time || Time.zone.parse("17:00")

    # 勤務日の0時からの分で数える(翌日の時刻は 24時間 = 1440分 を足した分)
    day_minute = ->(time, ending: false) { @group.start_time ? @group.day_minute(time, ending:) : ShiftClock.minutes(time) }
    current = day_minute.(group_start)
    end_m   = @group.start_time && @group.end_time ? day_minute.(group_end, ending: true) : ShiftClock.minutes(group_end)

    rules = @group.rotation_group_time_rules.to_a

    while current < end_m
      active_rule = rules.find do |r|
        r_start = day_minute.(r.start_time)
        # ★ 修正: end_time は nullable(マイグレーションで明示的にNULL許可)なのに
        # r.end_time.hour を呼んでいたため、終了時刻なしの例外ルールが1件でも
        # あると NoMethodError で時間割の生成・表示が落ちていた。終了時刻なしは
        # 「その開始時刻から終業まで」適用されるものとして扱う
        # (削除した旧 ScheduleGeneratorService も同じ解釈だった)。
        r_end = r.end_time ? day_minute.(r.end_time, ending: true) : end_m
        r_end += ShiftClock::DAY_MINUTES if r_end <= r_start
        current >= r_start && current < r_end
      end

      duration = active_rule ? active_rule.slot_duration_minutes : @group.slot_duration_minutes

      nxt = [ current + duration, end_m ].min

      # 刻みの時刻は決まった日の0時から数える(翌日の分は次の日付。ShiftClock.slot_time)
      slots << [ ShiftClock.slot_time(current), ShiftClock.slot_time(nxt) ]
      current = nxt
    end

    slots
  end
end
