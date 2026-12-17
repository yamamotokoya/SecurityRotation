# 班ごとの時間割(交代・休憩)を作る。班のメンバーが、ローテーション順(巡回順序)どおりに
# 配置場所と休憩を順番に回る(班をまたいで休憩回しを共有する班は SharedReliefScheduler)。
# ここで回すのは、現場の設定(Site#shared_relief)が「ローテーションごと・配置場所ごとに付ける」の日の班と、標準(現場全体)の日でも
# コマの刻みがほかとそろわず休憩回しを共有できない班・交代ありの配置(SharedReliefScheduler の先頭の「休憩回しの範囲」)。
#
# ■ 時間割の範囲(作り手の決め 2026-12-11 案2・案D。くわしくは RotationGroup#schedule_window)
# 班の「時間の編集」の時刻が現場より短くても、その側にほかのローテーション・一日中の交代ありの配置の班がいなければ、
# 現場の始業・終業までコマを作る(出勤した人は終業まで時間割に残る。配置場所の必要な時間の外は休憩・待機)。
# 早番・遅番のように班を勤務の区切りに使う現場は広げない。班の時刻が現場より長ければ長い分も残す。現場の時間と重ならない班
# (夜勤など)・現場の始業・終業を決めていない現場は、今までどおり班の時刻
# ■ 配置どおりに始める(作り手の声 2026-11-27)
# 時間割の最初のコマは、配置の画面の配置(WorkDay#assignments。自動配置の結果か、名札を動かした結果)どおりの配置場所に
# その人が入り、そこからローテーション順に回る(assigned_phases)。配置に無い人(待機から入った人)は残りの役割(休憩など)から。
# 配置は自動配置(StaffAllocator)が資格・評価を見て決めたものなので、資格者を散らす並べ替え(spread_qualified)はしない
# (手で動かした分は責任者の判断として尊重する)。資格が足りなくなるコマは、下の入れ替えと、時間割の画面の資格の知らせで扱う。
# 配置が無い(自動配置をしていない)ときだけ、今までどおり評価の順に並べ、資格者を散らす。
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
# - NGペアが同じ配置場所になる入れ替えはしない。固定配置は入れ替えない
# ■ 配置場所の必要な時間(Post の先頭の「必要な時間」。2026-11-26。例外配置〈✎〉の代わり。2026-12-01 に作り直し)
# - 必要な時間のある配置場所を組み込んだローテーション(timed_rotation?)は、その班だけのまとまりで SharedReliefScheduler を
#   使って回す(共有の記録は書かない。record: false。「休憩回しを共有中」とも出さない)。ここでもローテーション順を守る
#   (作り手の決め 2026-12-01。決まりの詳しくは SharedReliefScheduler の先頭の「1つの班だけで回す」):
#   前のコマで順番の k 番目の配置場所にいた人は、次のコマは順番で次の(そのコマで必要な)配置場所へ進み、順番の最後を
#   終えた人は休憩に入る。順番に「休憩」の印があればその位置で休む。空いた配置場所には、休憩が長く続いている人
#   (同じなら1日の休憩が多い人)が入る。必要な時間の外の配置場所は順番から飛ばす。特定時間の配置(必要な時間がローテーションの始業〜終業の
#   50%以下のもの。Post#spot?。名札は付かない)へは順番で進めず、そのコマで休んでいる人のうち1日の休憩がいちばん多い人が入る(1日の休憩の偏りを減らすため)。
#   時間だけの配置場所が1つも要らない時間は、一日中の配置場所だけのローテーションと同じ回り方
#   (4人で2か所なら「入口 → 出口 → 休 → 休」。下の role_sequence と同じ)。一日中の配置場所だけのローテーションは今までどおり
# - どのローテーションにも組み込まない、必要な時間のある配置場所(Post#open_on?)は、班として回さず、全部の班の時間割を
#   作ったあとに、その時間に休憩中の人を入れる(OpenPostFiller)。班の時間割を作り直すたびに入れ直す(fill_open)。
#   その日に休憩中の人を出せる配置場所(ローテーション・一日中の交代ありの配置)が無ければ(作り手の決め 2026-12-11)、
#   その配置場所は1つの班として、必要な時間のある配置場所を組み込んだローテーションと同じに回す(timed_rotation?。
#   自動配置で名札を付けた人と余った人で交代し、必要な時間の外は休憩。交代なしの配置の人も、必要な時間の外は交代に入る)。
#   必要な時間が1コマ以内の配置場所(Post#short_on?)は、交代なしの配置でもここに入る(Post の先頭の (D)。作り手の決め 2026-12-11 の2回目)。
#   その班は交代なしの配置の班のままなので、休憩中の人が入っても交代なしの配置の人として数えない(fixed_duty_windows)
# - 交代なしの配置の必要な時間の外(作り手の決め 2026-12-10。Post の先頭の「必要な時間」):
#   休憩の時間を決めていない交代なしの配置で、必要な時間の外のコマがあれば、その人はその時間、ほかの班(ローテーション・
#   交代ありの配置)の交代・休憩回しに入る(待機にしない)。一括で作るとき(call_grouped_by_code)に、余った人と同じ振り分け
#   (distribute_relievers!)でどこかの班に足す(交代なしの配置の班のメンバーのまま)。
#   その班の時間割では、交代なしの配置で必要な時間に入るコマ(fixed_duty_windows)だけ、その人を外して回す
#   (来た時刻と同じ形で、人の顔ぶれが変わるコマから後を組み直す。generate_own)。交代なしの配置の班の時間割には、
#   ほかの班に入っている時間の待機を書かない(lent_spans)。どちらかの班を作り直したら、もう一方も作り直す(linked_groups)。
#   休憩の時間を決めた交代なしの配置・一日中の交代なしの配置は今までどおり(必要な時間の外は待機)
# ローテーションに入る人数(build_cluster_data)は時間で数える: 最低これだけ入れるのは同時に要る人数、余った人を配るときの
# 「人数 ÷ 必要人数」は延べの人数(Post の先頭の「必要な時間」。一日中の配置場所だけなら今までと同じ)。
# ■ 人が足りないコマ(作り手の決め 2026-12-11 の3回目。SharedReliefScheduler の先頭の「人が足りないコマ」と同じ。fill_by_rank!)
# 必要な人数に足りないコマは、重要な配置場所 → 一日中の配置場所 → 必要な時間のある配置場所 の順に埋め、短い配置場所から空ける。
# 一日中の配置場所だけのローテーションでは、空く配置場所がローテーション順に移るので、重要な配置場所が空くコマだけ
# 重要でない配置場所の人をそこへ移す(人が足りている日・固定配置は変えない)。
# ■ 時間割のマスの変更(ScheduleOverride の先頭。休憩・必要な時間の配置場所)
# その人のその時刻は変更どおりにし、抜けた配置場所はだれも入れずに空けておく(資格者の入れ替えでも動かさない)。
# 作り直しても残る(来た時刻から後だけ組み直すときも)。
# ■ 交代なしの配置の休憩の時間(Post の先頭の「休憩の時間」)
# 休憩の始まりが入っているコマから休憩の長さの分(Post#break_slot_minutes)を、その配置場所の人の休憩にする
# (配置場所は空く。交代の人は入れない。資格者の入れ替えもしない)。
#
# 別の業種で「資格者が休憩中でも、資格の要る配置場所を資格の無い人にしない(空けない)」という要望が出たら、
# 現場ごとの設定を足す(今は足さない)。
#
# ■ 当日の朝に足した人は、来た時刻から後だけ組み直す(from_minute。ROADMAP 2-14 の3・案A。作り手の決め 2026-11-25)
# 前の日に作って配った時間割に、当日の朝に出勤者を足す(時間割の画面で、どのローテーションにも入っていない人を
# ドラッグする)ときは、来た時刻(arrival_minute)より前のコマは1マスも変えず、来た時刻から後のコマだけを作り直す。
# - 来た時刻は、責任者が選んだ時刻か、選ばなければ今の時刻を、コマの区切りに切り上げたもの(arrival)。
#   時間割が始まっていれば、今より前の時刻を選んでも今の次の交代から(済んだコマは変えない)。
#   選ばずに、まだ1コマ目が始まっていない(明日の分・朝の始業前)ときは、今までどおり1日分を作り直す。
#   選んだ時刻が時間割の外のとき・最後のコマが始まっているときは、足さずに案内する
# - 休憩回しを共有している班は、まとまり全部の班のコマを合わせて来た時刻を決める(始業・終業がずれていても、
#   ほかの班の済んだコマを作り直さない)
# - 前のコマはそのまま残し、ローテーション順は前のコマの続きから回す(前のコマから、一人ひとりがローテーション順の
#   どこにいたかを読み取る)。足した人の分だけ休憩の枠が1つ増え、足した人はローテーション順の先頭の配置場所から入る
#   (そのとき先頭の配置場所へ移るはずだった人が、増えた休憩に入る)
# - 1日の休憩の数(資格者の入れ替えで使う)は、前のコマの休憩も入れて数える
# - 名札を入れ替えただけのコマは、来た時刻より後は作り直しで元に戻る(前のコマはそのまま)
# - 休憩回しを班をまたいで共有している班は、まとまりごと同じ時刻から後を作り直す
#   (SharedReliefScheduler の先頭)
# - 来た時刻は、その日のメンバーの行に保存する(RotationGroupStaff#arrival_minute。作り手の決め 2026-11-25 案1)。
#   どの作り直しでも(あとから別の人を足したとき・設定を変えたとき・名札を動かしたあと・
#   ［時間割を作る］・一括作成・［配置から時間割まで作る］でも)、その人は来た時刻より前のコマに入れない
#   (現場では、遅れて来る人は作り直しても遅れて来るため)。ローテーションから外すと来た時刻も消える。
#   来た時刻が作り直す範囲より後の人は、来た時刻まで除いて作り、来た時刻ごとに、その時刻から後を足して組み直す
# - まだ時間割の無いローテーションに来る時刻を選んで足したときも、その時刻を残し(範囲は設定のコマから。planned_arrival)、
#   時間割を作るとその時刻から入る
# - 足したのに入れるコマが1つも無いとき(休憩回しが入る時間が終わっているなど)・作り直せなかったときは、足さずに案内する
#   (RotationGroupsController#add_staff)
# - 名札1つの入れ替えで来る時刻より前のコマに入れたときは、止めずに帯で知らせる
class RotationScheduleGenerator
  # date: 時間割を作る日付。コマ・メンバーはこの日付の分だけを
  # 読み書きし、他の日付の時間割には触れない。
  # from_minute: 来た時刻(勤務日の0時からの分。arrival_minute)。これより前に始まるコマは残し、後ろだけ作り直す。
  # nil なら1日分を作り直す
  # arrivals: その日の来た時刻({ スタッフID => 分 })。省略したらメンバーの行から読む(RotationGroupStaff.arrivals_on)
  # fill_open: false なら、作ったあとに、どこにも組み込まない必要な時間のある配置場所へ人を入れ直さない
  # (一括で作るとき〈call_grouped_by_code〉は、全部の班を作ってから1回だけ入れる)
  # follow: false なら、交代なしの配置の人を貸し借りしている班(linked_groups)を作り直さない(一括で作るとき・作り直しの中から呼ぶとき)
  def initialize(rotation_group, date: Current.work_date, assignments: nil, from_minute: nil, arrivals: nil, fill_open: true, follow: true)
    @fill_open = fill_open
    @follow = follow
    @group = rotation_group
    @date = date
    @from_minute = from_minute
    @arrivals = arrivals
    @kept_slots = []
    @staffs = rotation_group.staffs_on(date).to_a
    # その日(今の勤務)に必要な配置場所だけ(RotationGroup#posts_on。不要の配置場所が時間割に入らないように)
    @posts = rotation_group.posts_on(date).to_a
    @score_book = ScoreBook.new(@staffs, date)

    # ★ 修正: assignments(session[:assignments])は配置の画面での一括配置時の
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
  end

  # 班の作り直しと、どこにも組み込まない配置場所への入れ直しは、1つのトランザクションで書く(途中で失敗したら両方戻す)
  def call
    return clear_unused_day! if unused_on_day?

    from_minute = @from_minute
    ScheduleSlot.transaction do
      # 入れ直すのは、作り直す班の人(作り直す前と後のメンバー)にかかわる分だけ(OpenPostFiller の先頭)
      members = -> { RotationScheduleGenerator.bundle_for(@group, @date).flat_map { |group| group.staffs_on(@date).ids } }
      staff_ids = open_group? ? nil : members.()
      success =
        if SharedReliefScheduler.shared_on?(@group, @date)
          # 休憩回しを班をまたいで共有した日は、共有した班ごと作り直す
          SharedReliefScheduler.regenerate!(@group, @date, from_minute: @from_minute)
        elsif open_group?
          # どこにも組み込まない必要な時間のある配置場所は、休憩中の人を入れ直すだけ(OpenPostFiller)
          true
        elsif timed_rotation?
          timed_rotation_call
        else
          generate_own
        end
      # 交代なしの配置の人を貸し借りしている班も作り直す(クラスの先頭の「交代なしの配置の必要な時間の外」)
      linked = success && @follow ? self.class.linked_groups(@group, @date) : []
      linked.each do |group|
        RotationScheduleGenerator.new(group, date: @date, from_minute:, arrivals: @arrivals, fill_open: false, follow: false).call
      end
      linked_ids = linked.flat_map { |group| group.staffs_on(@date).ids }
      # 休憩中の人が変わるので、どこにも組み込まない必要な時間のある配置場所に入れ直す(OpenPostFiller の先頭)
      OpenPostFiller.refill!(@date, from_minute:, staff_ids: staff_ids && (staff_ids | members.() | linked_ids)) if success && @fill_open
      success
    end
  end

  # その日(この写しの勤務)は使わない班か: 配置場所はつながっているのに、その日に使う配置場所(RotationGroup#posts_on)が無い。
  # 勤務を分けた現場で、ある勤務の欄の回る配置場所を全部外したとき(その勤務ではこのローテーションを使わない。作り手の決め 1 の案A)と、
  # その日「不要」にした配置場所だけの班。前は「作り直しに失敗しました」と出て、古いコマが残っていた(2026-12-17 レビュー)
  def unused_on_day? = @posts.empty? && @group.posts.exists?

  # 使わない班の、その日のコマとメンバーを消す(コマは記録へ先に残す)。メンバーだった人は「どのローテーションにも入っていない
  # 出勤の人」に出るので、責任者が別のローテーションへ入れられる。済んだ日は呼ぶ側で作り直さない(regenerate_group の :closed)。
  # 休憩回しを共有した記録は触らない(次に配置から時間割まで作ると、この班を除いて組み直す)
  def clear_unused_day!
    ScheduleSlot.transaction do
      slots = @group.slots_on(@date)
      ScheduleRecorder.preserve!(slots)
      slots.destroy_all
      @group.rotation_group_staffs.where(work_date: @date).destroy_all
    end
    true
  end

  # どこにも組み込まない、必要な時間のある配置場所だけの班(OpenPostFiller が人を入れる)
  def open_group? = @posts.any? && @posts.all? { |post| post.open_on?(@date) }

  # 必要な時間のある配置場所を組み込んだローテーション(クラスの先頭の「必要な時間のある配置場所を組み込んだローテーション」)
  def timed_rotation? = !@group.fixed? && @posts.any? { |post| !post.all_day? }

  private def timed_rotation_call
    return false if @staffs.empty? || @posts.empty?

    regulars = @staffs.sort_by { |staff| @score_book.sort_key(staff) }
    SharedReliefScheduler.new([ @group ], regulars: { @group.id => regulars }, relievers: [], date: @date,
                                          from_minute: @from_minute, arrivals: @arrivals, record: false).call
  end

  private def generate_own
    return false if @staffs.empty? || @posts.empty?

    ScheduleSlot.transaction do
      slots = @group.slots_on(@date).to_a
      arrivals = @arrivals || RotationGroupStaff.arrivals_on(@date, group_ids: [ @group.id ])
      @kept_slots = @from_minute ? slots.select { |slot| slot.start_minute < @from_minute } : []
      # 前のコマが1つも無ければ(まだ時間割が無い班)、1日分を作る
      @from_minute = nil if @kept_slots.empty?
      ScheduleSlot.where(id: (slots - @kept_slots).map(&:id)).destroy_all

      # 作り直す範囲より後に来た人は、来た時刻まで除いて作り、来た時刻ごとに、その時刻から後を足して組み直す。
      # 交代なしの配置の必要な時間に入っている人も、そのコマは除き、顔ぶれが変わるコマから後を組み直す
      # (クラスの先頭の「交代なしの配置の必要な時間の外」)
      everyone = @staffs
      later = arrivals.select { |staff_id, minute| everyone.any? { |staff| staff.id == staff_id } && (@from_minute.nil? || minute > @from_minute) }
      away = self.class.fixed_duty_windows(everyone.map(&:id), @date, except_group_ids: [ @group.id ])
      roster = lambda do |(from, to)|
        everyone.reject do |staff|
          later.fetch(staff.id, from) > from || away.fetch(staff.id, []).any? { |start, finish| start < to && finish > from }
        end
      end
      minutes = calculate_time_slots.map { |a, b| [ ShiftClock.slot_minute(a), ShiftClock.slot_minute(b) ] }
      minutes = minutes.select { |from, _| from >= @from_minute } if @from_minute
      minutes.chunk_while { |a, b| roster.(a) == roster.(b) }.each_with_index do |segment, i|
        @staffs = roster.(segment.first)
        if i.positive?
          minute = segment.first.first
          current = @group.slots_on(@date).to_a
          @kept_slots = current.select { |slot| slot.start_minute < minute }
          @from_minute = minute
          ScheduleSlot.where(id: (current - @kept_slots).map(&:id)).destroy_all
        end
        generate_all_slots
      end
      @staffs = everyone
    end
    true
  end

  # 当日の朝に足した人の「来た時刻」(クラスの先頭の「来た時刻から後だけ組み直す」)。
  # minute: 作り直しを始めるコマの始まり(勤務日の0時からの分)。nil なら1日分を作り直す。
  # error: 足せないときの案内(足さずに戻す)。started: 実際の開始が、選んだ時刻より後に切り上がったか
  Arrival = Struct.new(:minute, :error, keyword_init: true)

  # 休憩回しを共有している班は、まとまり全部の班のコマを合わせて見る
  # (始業・終業がずれる班どうしで、ほかの班の済んだコマ・残りのコマを作り直さないように)
  def self.bundle_for(group, date)
    record = SharedReliefScheduler.shared_record_for(group, date)
    return [ group ] unless record

    (RotationGroup.where(id: record["group_ids"]).to_a + [ group ]).uniq
  end

  # その班(まとまり)に、その日の時間割がもうあるか
  def self.scheduled_on?(group, date) = ScheduleSlot.where(rotation_group_id: bundle_for(group, date).map(&:id), work_date: date).exists?

  # at: 責任者が選んだ時刻(「09:00」。夜勤の班では始業より前の時刻は翌日。「翌02:00」も受け付ける)。
  # 選ばなければ今の時刻。どちらも、その時刻か後のいちばん近いコマの始まりに切り上げる。
  # - 時間割が始まっていれば、今より前の時刻を選んでも今の次の交代から(済んだコマは1マスも変えない)
  # - 始まる前(明日の分・始業前)で時刻を選ばなければ、1日分を作り直す(nil)。1コマ目の始まりを選んでも同じ
  # - 選んだ時刻が、1コマ目の始まり〜最後のコマの始まりの外なら、足さずに案内する
  # - 最後のコマが始まっていれば、足さずに案内する(時刻を選んでも同じ)
  # 選べる時刻の範囲は、足す先のローテーションの1コマ目の始まり〜最後のコマの始まり(own)。
  # 作り直しを始める境目・始まっているか・最後のコマが始まったかは、休憩回しを共有するまとまり全部のコマで見る
  def self.arrival(group, date, at: nil, now: Time.current)
    minutes = ->(g) { new(g, date:).time_slots.map { |a, _| ShiftClock.slot_minute(a) } }
    starts = bundle_for(group, date).flat_map(&minutes).uniq.sort
    own = minutes.(group)
    return Arrival.new if starts.empty? || own.empty?

    first, last = starts.min, starts.max
    now_minute = ((now - ShiftClock.at(date, 0)) / 60.0).ceil
    if now_minute > last
      return Arrival.new(error: "最後のコマが始まっているため、この日の時間割には入れられません。")
    end

    chosen = nil
    if at.present?
      parsed = ShiftClock.parse(at)
      time, next_day = parsed
      chosen = next_day ? ShiftClock.with_next_day(time, true) : group.day_minute(time) if parsed
      unless chosen&.between?(own.min, own.max)
        return Arrival.new(error: "来る時刻は #{ShiftClock.label(own.min)}〜#{ShiftClock.label(own.max)} の間で選んでください。")
      end
    end

    started = now_minute > first
    target = started ? [ chosen, now_minute ].compact.max : chosen
    return Arrival.new if target.nil? || target <= first

    Arrival.new(minute: starts.find { |minute| minute >= target })
  end

  # まだ時間割の無い班に、来る時刻を選んで足すとき(時間割は1日分を作る)。範囲は班の設定のコマから
  # (1コマ目の始まり〜最後のコマの始まり)。選んだ時刻をコマの区切りに切り上げて保存し、時間割を作るとその時刻から入る。
  # 選ばない・1コマ目の始まりを選んだときは nil(最初から)
  def self.planned_arrival(group, date, at: nil)
    return Arrival.new if at.blank?

    own = new(group, date:).time_slots.map { |a, _| ShiftClock.slot_minute(a) }
    return Arrival.new if own.empty?

    parsed = ShiftClock.parse(at)
    chosen = (parsed[1] ? ShiftClock.with_next_day(parsed[0], true) : group.day_minute(parsed[0])) if parsed
    unless chosen&.between?(own.min, own.max)
      return Arrival.new(error: "来る時刻は #{ShiftClock.label(own.min)}〜#{ShiftClock.label(own.max)} の間で選んでください。")
    end

    minute = own.find { |m| m >= chosen }
    Arrival.new(minute: (minute unless minute == own.min))
  end

  # 来た時刻だけを返す(nil は1日分を作り直す・足せない)
  def self.arrival_minute(group, date, **options) = arrival(group, date, **options).minute

  # 🆕 全ポストを rotation_group_code（無い場合はポスト単位）でグループ分けし、
  # コードごとに独立した RotationGroup へ、それぞれ独立して時間割を作り直す。
  # 既に同名のグループがあれば、その時間設定（交代時間・始業/終業時刻・コマごとの
  # ルール）はそのまま維持したまま、担当ポスト・担当スタッフと時間割だけを
  # 最新の内容で作り直す（無ければ既定値で新規作成）。
  # 配置の画面での「一括生成」から呼び出される想定。
  # 戻り値: [{ group:, success: }, ...]
  # standby: 配置の画面で、待機の人を手で班に決めた分({ "班のID" => [スタッフID, ...] }、cluster_id を参照)
  # clear_changes: true なら、その日の時間割のマスの変更(ScheduleOverride)を持ち越さない(［配置から時間割まで作る］。
  # 配置からやり直すため)。［この配置で時間割を作る・作り直す］では残す(ScheduleOverride の先頭)
  def self.call_grouped_by_code(date: Current.work_date, assignments: nil, standby: {}, clear_changes: false)
    # その日の来た時刻(RotationGroupStaff の先頭)。メンバーを書き直す前に読み、最後に書き戻す(遅れて来る人は、新しく作っても遅れて来る)
    arrivals = RotationGroupStaff.arrivals_on(date)
    ScheduleOverride.where(work_date: date).destroy_all if clear_changes
    # 🆕 「登録済みのポスト」ではなく「本日必要として有効化されているポスト」
    # だけを対象にする(Staff.attending_on と同じ考え方)
    posts = Post.active_on(date).includes(:post_activations).to_a
    # 自動配置は本日出勤しているスタッフだけで構成しているため、時間割生成の
    # 補充・余剰要員プールも同じ母集団に揃える(そうしないと欠勤者が
    # 「必須人数を満たすための補充」や「休憩要員」として紛れ込んでしまう)
    staffs = Staff.attending_on(date).to_a

    if posts.empty? || staffs.empty?
      # ★ 追加: 本日必要なポスト/出勤スタッフが1件も無い場合でも、掃除だけは
      # 必ず行う。ここで早期returnしてしまうと、前日まで有効だったポストを
      # 「本日不要」に切り替えた結果アクティブなポストが0件になったケースで、
      # 前回のグループ・時間割が一切消えずに残ってしまっていた。
      protected_group_ids = protect_dormant_post_groups!(Post.all.to_a)
      clear_shared_relief!(protected_group_ids, date)
      clear_schedule_on!(protected_group_ids, date)
      unlink_stale_post_group_memberships(Post.all.to_a, protected_group_ids, from_date: date)
      return []
    end

    score_book = ScoreBook.new(staffs, date)
    # 余った人はまだ配らずに持っておき、休憩回しを共有する班が決まってから配る
    # 休憩回しを共有する班では、待機の人は班をまたいで回るので、手で決めた班は使わない
    shared_ids = shared_cluster_ids(posts, date)
    standby = (standby || {}).reject { |cluster, _| shared_ids.include?(cluster) }
    cluster_data, surplus = build_cluster_data(posts, staffs, assignments || {}, score_book:, date:, hold_surplus: true, standby:,
                                               shared_ids:)

    groups = cluster_data.to_h do |key, data|
      rotation_group = find_or_create_group_for_cluster(key, data)
      rotation_group.post_ids = data[:posts].map(&:id)
      [ key, rotation_group ]
    end

    # 休憩回しを共有するまとまり(固定配置でなく、コマの刻みが同じ班・交代ありの配置どうし。
    # 刻みごとに別のまとまり。SharedReliefScheduler の先頭)。共有する班には余った人を足さず、「休憩回し」の人にする
    shared_bundles = SharedReliefScheduler.shared_bundles(groups.values.uniq, date)
    shared_key_bundles = shared_bundles.map { |bundle| groups.select { |_, group| bundle.include?(group) }.keys }
    shared_keys = shared_key_bundles.flatten(1)
    # どこにも組み込まない、必要な時間のある配置場所(休憩回しを共有するまとまりに入らないもの)は、班として回さず、
    # 全部の班を作ったあとに休憩中の人を入れる(OpenPostFiller)。その班に入っていた人は、余った人に戻す
    open_keys = cluster_data.select { |key, data| data[:open] && !shared_keys.include?(key) }.keys
    open_keys.each { |key| surplus.concat(cluster_data.delete(key)[:staffs]) }
    relievers = distribute_relievers!(cluster_data, surplus, shared_bundles: shared_key_bundles)
    # 交代なしの配置の人のうち、必要な時間の外のコマがある人は、余った人と同じ振り分けで、ほかの班の交代・休憩回しにも入れる
    # (クラスの先頭の「交代なしの配置の必要な時間の外」。余った人を配り終えてから足す)
    lent = cluster_data.select { |key, data| lendable_fixed?(data, groups[key], date) }.values.flat_map { |data| data[:staffs] }.uniq
    distribute_relievers!(cluster_data, lent, shared_bundles: shared_key_bundles).each_with_index { |list, i| relievers[i].concat(list) } if lent.any?
    clear_shared_relief!(groups.values.map(&:id), date)
    open_keys.each { |key| clear_schedule_on!([ groups[key].id ], date) }

    # メンバーを先に全部書いてから作る(交代なしの配置の人を貸し借りする班は、相手の班のメンバーを見て作るため)。
    # 交代なしの配置の班は最後に作る(休憩回しを共有するまとまりのメンバーは、まとまりを作ったときに決まるため)
    cluster_data.each { |key, data| groups[key].set_staffs_on!(date, data[:staffs].map(&:id)) }
    fixed_keys, own_keys = (cluster_data.keys - shared_keys).partition { |key| cluster_data[key][:type] == "fixed" }
    build = ->(key) { { group: groups[key], success: new(groups[key], date: date, arrivals:, fill_open: false, follow: false).call } }
    results = own_keys.map(&build)

    shared_bundles.zip(shared_key_bundles, relievers).each do |bundle, keys, bundle_relievers|
      regulars = keys.to_h { |key| [ groups[key].id, cluster_data[key][:staffs] ] }
      success = SharedReliefScheduler.new(bundle, regulars:, relievers: bundle_relievers, date:, arrivals:).call
      results.concat(bundle.map { |group| { group:, success: } })
    end
    results.concat(fixed_keys.map(&build))

    if open_keys.any?
      OpenPostFiller.refill!(date)
      results.concat(open_keys.map { |key| { group: groups[key], success: true } })
    end

    # ★ 追加: 本日「不要」なポストも、現在選択しているグループ自体の存在・
    # 所属は維持する(本日の必要/不要とグループへの所属設定は別の関心事の
    # ため)。これをしないと、配置場所一覧(候補グループ表示)には出ている
    # のに、本日たまたま不要なだけで一時的に空になったグループが下の
    # 掃除処理で削除されてしまい、ローテーショングループ一覧には出てこない
    # ……という表示の食い違いが起きる。
    dormant_posts = Post.where.not(id: posts.map(&:id)).to_a
    protected_group_ids = protect_dormant_post_groups!(dormant_posts)

    # ★ 修正: 保護したグループのうち、今回の生成対象にならなかったもの
    # (＝担当ポストがすべてこの日「不要」なグループ)は、この日付の時間割を
    # 空にする。残しておくと、時間割作成後に配置場所を「不要」へ減らして
    # 作り直しても、前回のコマが残ってその配置場所が時間割に出続けてしまう。
    clear_schedule_on!(protected_group_ids - results.map { |r| r[:group].id }, date)

    # ★ 修正: ここは today(本日必要な)posts ではなく、登録の全ポストを
    # 渡す。本日「不要」に切り替えたポストは今回のクラスタ分けに含まれない
    # ため、そのポストの担当グループ・古いコマを掃除する対象にもならず、
    # 前回有効だった頃のグループ・時間割が消えずに残ってしまうのを防ぐ
    # (ただし上のprotected_group_idsに含まれる、選択中のグループ自体は除く)。
    unlink_stale_post_group_memberships(Post.all.to_a, (results.map { |r| r[:group].id } + protected_group_ids).uniq, from_date: date)
    RotationGroupStaff.restore_arrivals!(date, arrivals, group_ids: results.map { |r| r[:group].id })

    results
  end

  # 本日「不要」なポストでも、現在選択中のグループ自体は作成・維持する
  # (無ければ既定値で新規作成、既存なら種別とメンバーシップだけ同期)。
  # 前に例外専用だった配置場所(posts.exception_only。列は読むだけ)は、時間割に入れない古い配置場所なので、
  # 不要な日にローテーションを作らない(その日に「必要」にしたときだけ、ほかの配置場所と同じに作る。Post の先頭)
  # 戻り値: 保護対象のRotationGroup IDの配列
  # 不要な配置場所はローテーションにつながない(ローテーションの設定だけ残す)。つなぐと、1つのローテーションだけを作り直したとき
  # (ローテーション順・交代の間隔の変更、人の追加)に、その日不要の配置場所が時間割に入っていた(2026-12-17)
  def self.protect_dormant_post_groups!(dormant_posts)
    dormant_posts.reject(&:exception_only?).filter_map { |post| RotationGroup.for_post!(post, link: false)&.id }.uniq
  end

  # 指定グループの、その日付のコマ・メンバーだけを消す
  # (グループ自体と他の日付の時間割は残す)
  def self.clear_schedule_on!(group_ids, date)
    return if group_ids.empty?

    ScheduleSlot.where(rotation_group_id: group_ids, work_date: date).destroy_all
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
    # 班を文字で表す(配置の画面で待機の人を班に決めて保存するときに使う)
    def cluster_id(key) = key.join(":")

    # その日に休憩回しを共有する班の cluster_id(現場の設定が「ローテーションごと・配置場所ごとに付ける」なら空)
    def shared_cluster_ids(posts, date)
      groups = posts.group_by { |post| group_key_for(post, date) }.to_h do |key, group_posts|
        [ key, RotationGroup.find_by(name: key.first == "multi_post" ? key.last : group_posts.first.name) ]
      end.compact
      shared = SharedReliefScheduler.shared_groups(groups.values.compact, date)
      groups.select { |_, group| shared.include?(group) }.keys.map { |key| cluster_id(key) }
    end

    # hold_surplus: true なら、余った人を班に配らずに [cluster_data, 余った人] を返す
    # standby: 待機の人を手で班に決めた分。その班に先に入れ、残りの人だけを自動で振り分ける
    # spans: 班の勤務時間の覚え(cluster_span。何度も試す呼び出し側〈RestForecast〉が同じ Hash を渡して、読み直しを減らす)
    # ng_pairs: NGペアを同じローテーションに入れないときの組(rotation_ng_pairs。何度も試す呼び出し側は1回だけ作って渡す)
    # shared_ids: 休憩回しを全体で回す(共有する)班の cluster_id(shared_cluster_ids)。その班は、待機から最低人数を埋めるとき、
    #   特定時間の配置(Post#spot?)の分を数えない(下の Step 1)。regular_needs はその人数の覚え(spans と同じく、何度も試す呼び出し側が渡す)
    def build_cluster_data(posts, staffs, assignments, score_book: ScoreBook.new(staffs), date: Current.work_date, hold_surplus: false, standby: {}, spans: {},
                           ng_pairs: nil, shared_ids: [], regular_needs: {})
      post_groups = posts.group_by { |p| group_key_for(p, date) }
      sources = Post.open_sources(date, posts)
      ng_pairs ||= rotation_ng_pairs(posts)

      # 休憩中の人が入る配置場所(Post#open_on?)に名札が残っていても(その形になる前の配置・手動で付けた名札)、その人は
      # 専用の人ではないので、余った人として数える(ほかの配置場所の不足を先に埋められるように。本番で 2026-12-11 の3回目、
      # 更新前の配置の名札が短い配置に残り、休憩の見込みが「交代なし（休憩0）」、その人がほかの配置場所に回らなかった)
      open_keys = post_groups.select { |_, group_posts| group_posts.all? { |p| p.open_on?(date, sources:) } }.keys
      already_assigned_ids = post_groups.except(*open_keys).values.flatten
                                        .flat_map { |p| assignments[p.id.to_s] || assignments[p.id] || [] }.map(&:to_i).uniq
      unassigned_staffs = staffs.reject { |s| already_assigned_ids.include?(s.id) }

      cluster_data = {}
      post_groups.each do |key, group_posts|
        open = open_keys.include?(key)
        assigned = open ? [] : group_posts.flat_map { |p| assignments[p.id.to_s] || assignments[p.id] || [] }.map(&:to_i).uniq
        group_staffs = staffs.select { |s| assigned.include?(s.id) }
        # 人数は時間で数える(Post の先頭の「必要な時間」)。required_count は同時に要る人数(最低これだけは入れる)、
        # need は延べで数えた平均の人数(休憩の割合と、余った人の振り分けに使う)。一日中の配置場所だけなら、どちらも必要人数の合計
        from, to = spans[key] ||= cluster_span(key, group_posts, date)

        cluster_data[key] = {
          posts: group_posts,
          staffs: group_staffs,
          # どのローテーションにも組み込まない、必要な時間のある配置場所は、専用の人を取らない(休憩中の人が入る。OpenPostFiller)
          required_count: open ? 0 : Post.peak_need(group_posts, from, to),
          need: Post.average_need(group_posts, from, to),
          open:,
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
      # ローテーションごとの現場では、ローテーションにいる人と NGペアの人を後回しにする(ほかにいなければ入れる。distribute_relievers!)
      # 休憩回しを全体で回す班は、通常の配置(名札の付く配置場所)の同時に要る人数までだけ埋める。特定時間の配置には
      # その時間に休んでいる人(全体の休憩回し・ほかの持ち場の人)が入るので、その分の人を特定のローテーションに
      # 固定しない(作り手の決め 2026-12-01。本番で、待機の人が1人だけ「池之端門の休憩要員」になっていた)。
      # ローテーションごとの現場は今までどおり、特定時間の配置の分も数える(その分の人はローテーションの休憩回しになる)
      cluster_data.sort_by.with_index { |(_, data), i| [ data[:posts].any?(&:important?) ? 0 : 1, i ] }.each do |key, data|
        floor = shared_ids.include?(cluster_id(key)) ? (regular_needs[key] ||= regular_need(data, date, *spans[key])) : data[:required_count]
        missing_count = floor - data[:staffs].size
        next unless missing_count > 0 && unassigned_staffs.any?

        # 重要な配置場所を含む班へは、D(要注意人物)の人を後回しにする(ほかにいなければ入れる)
        important = data[:posts].any?(&:important?)
        sorted_pool = unassigned_staffs.sort_by { |s| [ important && s.caution? ? 1 : 0, *score_book.sort_key(s) ] }
        missing_count.times do
          break if sorted_pool.empty?

          added = sorted_pool.find { |s| !ng_in_rotation?(key, data[:staffs], s, ng_pairs) } || sorted_pool.first
          sorted_pool.delete(added)
          data[:staffs] << added
          unassigned_staffs.delete(added)
        end
      end

      return [ cluster_data, unassigned_staffs ] if hold_surplus

      distribute_surplus!(cluster_data, unassigned_staffs, ng_pairs:)
      cluster_data
    end

    # Step 2: 残った余剰メンバーを各グループへ「均等」に休憩回し要員として分配する。
    # 「人数 ÷ 必要人数」がいちばん小さい所へ1人ずつ足す(休憩の割合 (人数 − 必要人数) ÷ 人数 がなるべくそろう)。
    # ★ 追加: 固定配置(fixed)は終日同じ顔ぶれで固定するタイプで、休憩要員を
    # 回す仕組みが無い(role_idxが常にstaff_idx固定＝待機要員が一日中待機の
    # ままになるだけ)。分配先の候補から外し、必要人数ぶんだけで完結させる。
    # 休憩要員は交代で班の持ち場に入るので、評価 D(要注意人物)の人は、重要な配置場所の
    # ない班へ先に回す(どの班にも重要な配置場所があるときは、ほかの人と同じに回す)。
    def distribute_surplus!(cluster_data, surplus, ng_pairs: nil)
      distribute_relievers!(cluster_data, surplus, ng_pairs:)
    end

    # distribute_surplus! と同じ振り分けで、休憩回しを共有するまとまり(shared_bundles: [[班のキー, ...], ...]。
    # コマの刻みごと)も、1つずつのまとまりとして数える。そこへ回った人は班に足さずに、そのまとまりの休憩回しにする。
    # 戻り値: [共有するまとまりごとの休憩回しの人, ...]
    # 班の中だけで回す班に資格が要る配置場所があれば、その班へ回すときに資格者を先に選ぶ(qualified_stand_in。
    # 班ごとの人数は変えず、だれを回すかだけ変える)
    # qualifications: 資格の決まりと資格の帳面(qualification_context)。何度も試す呼び出し側(RestForecast)は1回だけ作って渡す
    #
    # ■ NGペア(作り手の決め 2026-12-01。StaffAllocator の先頭)
    # 休憩回しが「ローテーションごと」の現場(Site#shared_relief? が切)では、NGペアの相手がいるローテーションへは回さない
    # (相手のいないローテーション・交代ありの配置のうち、今の決まりでいちばん人が足りない所へ)。どこにも回せなければ
    # 今の決まりで回す(配置の画面の「気をつけること」に「NGペアの◯◯さんと◯◯さんが同じローテーション「◯◯」に入っています」が出る。
    # RotationsHelper#ng_rotation_caution_texts)。資格者を代わりに回すとき(qualified_stand_in)も、相手のいる人は選ばない。
    # 全体で回す現場は今までどおり(時間割で、同じ時間に同じ配置場所にしないだけ)。
    # ng_pairs: rotation_ng_pairs の組。何度も試す呼び出し側(RestForecast)は1回だけ作って渡す
    def distribute_relievers!(cluster_data, surplus, shared_bundles: [], qualifications: nil, ng_pairs: nil)
      surplus = surplus.dup
      qualifications ||= qualification_context(cluster_data.values.flat_map { |data| data[:posts] }, cluster_data.values.flat_map { |data| data[:staffs] } + surplus)
      ng_pairs ||= rotation_ng_pairs(cluster_data.values.flat_map { |data| data[:posts] })
      relievers = shared_bundles.map { [] }
      pooled_keys = shared_bundles.flatten(1)
      # 「人数 ÷ 必要人数」の必要人数は、延べで数えた平均の人数(need。一日中の配置場所だけなら必要人数の合計)
      units = cluster_data.reject { |key, data| data[:type] == "fixed" || pooled_keys.include?(key) }
        .map { |key, data| { key:, data:, size: -> { data[:staffs].size }, required: data[:need] || data[:required_count], important: data[:posts].any?(&:important?) } }
      shared_bundles.each_with_index do |keys, i|
        bundle_data = cluster_data.values_at(*keys).compact
        next if bundle_data.empty?

        units << { data: nil, into: relievers[i], size: -> { bundle_data.sum { |d| d[:staffs].size } + relievers[i].size },
                   required: bundle_data.sum { |d| d[:need] || d[:required_count] }, important: bundle_data.any? { |d| d[:posts].any?(&:important?) } }
      end

      while surplus.any?
        staff = surplus.shift
        choices = units
        # NGペアの相手がいるローテーションへは回さない(どこにも回せなければ今の決まりで回す)
        apart = choices.reject { |unit| unit[:data] && ng_in_rotation?(unit[:key], unit[:data][:staffs], staff, ng_pairs) }
        choices = apart if apart.any?
        if staff.caution? && choices.any? { |unit| !unit[:important] }
          choices = choices.reject { |unit| unit[:important] }
        end
        target = choices.min_by { |unit| unit[:size].call.to_f / [ unit[:required], 1 ].max }
        break unless target

        # 資格が要る配置場所の班で、資格者が足りなければ、この人の代わりに余った人の中の資格者を回す(人数の振り分けは変えない)
        if target[:data] && (holder = qualified_stand_in(target, staff, surplus, qualifications, ng_pairs))
          surplus.delete(holder)
          surplus.unshift(staff)
          staff = holder
        end
        target[:data] ? target[:data][:staffs] << staff : target[:into] << staff
      end
      relievers
    end

    # 班の中だけで回す班に資格が要る配置場所があり、その資格の資格者が「席の数 + 1人」(1人が休んでも資格の要る
    # 配置場所に資格者が残る人数)に足りないとき、次に回す人(staff)が資格者でなければ、余った人の中から代わりの資格者を選ぶ
    # (重要な配置場所のある班へは D の人を選ばない)。代わりがいなければ nil
    def qualified_stand_in(unit, staff, surplus, qualifications, ng_pairs = Set.new)
      requirements = qualifications.requirements.values_at(*unit[:data][:posts].map(&:id)).compact.flatten
      return if requirements.empty?

      book = qualifications.book
      requirements.group_by(&:qualification_id).each do |qid, reqs|
        have = unit[:data][:staffs].count { |member| book.qualified?(member, qid) }
        next if have >= reqs.sum(&:required_count) + 1 || book.qualified?(staff, qid)

        holder = surplus.find do |other|
          book.qualified?(other, qid) && !(unit[:important] && other.caution?) &&
            !ng_in_rotation?(unit[:key], unit[:data][:staffs], other, ng_pairs)
        end
        return holder if holder
      end
      nil
    end

    # 通常の配置(特定時間の配置〈Post#spot?〉を除いた配置場所)の同時に要る人数。from・to は班の勤務時間(cluster_span)
    def regular_need(data, date, from, to)
      regular = data[:posts].reject { |post| post.spot?(date) }
      regular.size == data[:posts].size ? data[:required_count] : Post.peak_need(regular, from, to)
    end

    # NGペアを同じローテーションに入れない現場(休憩回しが「ローテーションごと」。Site の先頭)なら、NGペアの組
    # ({[スタッフID, 相手のID], ...}。両方の向き)。全体で回す現場・NGペアの無い現場は空
    def rotation_ng_pairs(posts)
      site = posts.first&.site || Current.site || Site.new
      return Set.new if site.shared_relief?

      NgPair.pluck(:staff_id, :ng_staff_id).flat_map { |a, b| [ [ a, b ], [ b, a ] ] }.to_set
    end

    # その班がローテーションで、NGペアの相手(ng_pairs)がもう入っているか
    def ng_in_rotation?(key, members, staff, ng_pairs)
      ng_pairs.any? && rotation_key?(key) && members.any? { |member| ng_pairs.include?([ staff.id, member.id ]) }
    end

    # 余った人の振り分け(distribute_relievers!)で使う、資格の決まり({ 配置場所ID => [決まり] })と資格の帳面。
    # 資格の要る配置場所が無ければ、帳面は読まない(空の帳面)
    QualificationContext = Data.define(:requirements, :book)
    def qualification_context(posts, staffs)
      requirements = QualificationBook.requirements_by_post(posts.map(&:id).uniq)
      QualificationContext.new(requirements:, book: QualificationBook.new(requirements.empty? ? [] : staffs))
    end

    # 班(cluster のキー)の勤務時間(勤務日の0時からの分 [始まり, 終わり])。人数を時間で数えるときに使う。
    # 班の RotationGroup があればその時間割を作る範囲(RotationGroup#schedule_window)、
    # まだ無ければ現場の始業・終業(Site の先頭)
    def cluster_span(key, posts, date = Current.work_date)
      name = key.first == "multi_post" && !key.last.to_s.start_with?("SINGLE_POST_") ? key.last : posts.first.name
      group = RotationGroup.find_by(name:)
      group = nil unless group&.start_time && group.end_time
      group ||= RotationGroup.new(start_time: (Current.site || Site.new).default_start_time, end_time: (Current.site || Site.new).default_end_time)
      group.schedule_window(date)
    end

    # その日の休憩回しの共有の記録を消す(一括生成で作り直す前に、古い共有で作り直さないように)。
    # 勤務が決まっていれば(Current.site_shift。SiteShift の先頭)、その勤務のまとまりの記録だけを消す
    # (記録は日の行に勤務をまたいで並ぶので、ほかの勤務の記録は残す)
    def clear_shared_relief!(group_ids, date)
      site_id = RotationGroup.unscoped.where(id: group_ids).pick(:site_id)
      return unless site_id
      return SharedReliefScheduler.drop_shared!(site_id, date, RotationGroup.ids) if Current.site_shift

      SharedReliefScheduler.save!(site_id, date, {})
    end

    # 必要な時間の外は、ほかの班の交代・休憩回しに入る交代なしの配置か(クラスの先頭の「交代なしの配置の必要な時間の外」)。
    # 交代なしの配置で、どの配置場所も休憩の時間を決めておらず、班のコマに必要な時間の外のコマがあるもの
    def lendable_fixed?(data, group, date)
      return false unless data[:type] == "fixed" && group && data[:staffs].any?
      return false if data[:posts].any? { |post| post.all_day? || post.break_windows.any? }

      slots = slot_minutes(group, date)
      fixed_duty_slots(slots, data[:posts]).size < slots.size
    end

    # 班のコマ([[始まり, 終わり], ...]。勤務日の0時からの分)
    def slot_minutes(group, date) = new(group, date:).time_slots.map { |a, b| [ ShiftClock.slot_minute(a), ShiftClock.slot_minute(b) ] }

    # 交代なしの配置の班のコマ(slot_minutes)のうち、配置場所に入るコマ(必要な時間と重なるコマ)
    def fixed_duty_slots(slots, posts) = slots.select { |from, to| posts.any? { |post| post.needed_between?(from, to) } }

    # 交代なしの配置の班で、その人が配置場所に入るコマ(必要な時間と重なるコマ。休憩の時間のコマも含む)。
    # { スタッフID => [[始まり, 終わり], ...] }(勤務日の0時からの分)。except_group_ids の班は見ない
    def fixed_duty_windows(staff_ids, date, except_group_ids: [])
      memberships = RotationGroupStaff.where(work_date: date, staff_id: staff_ids).where.not(rotation_group_id: except_group_ids)
                                      .pluck(:rotation_group_id, :staff_id)
      return {} if memberships.empty?

      # 1コマ以内の交代なしの配置で、休憩中の人が入るもの(Post#open_on?。OpenPostFiller が入れた人)は、専用の人ではないので数えない
      groups = RotationGroup.fixed.where(id: memberships.map(&:first)).to_a
      posts_of = groups.to_h { |group| [ group, group.posts_on(date).to_a ] }
      sources = Post.open_sources(date) if posts_of.values.flatten.any? { |post| post.short_on?(date) }
      windows = groups.reject { |group| sources && posts_of[group].any? && posts_of[group].all? { |post| post.open_on?(date, sources:) } }.to_h do |group|
        [ group.id, fixed_duty_slots(slot_minutes(group, date), posts_of[group]) ]
      end
      memberships.each_with_object(Hash.new { |h, k| h[k] = [] }) do |(group_id, staff_id), result|
        result[staff_id].concat(windows.fetch(group_id, []))
      end
    end

    # 交代なしの配置の班(group)の人が、ほかの班(交代なしの配置でない班)に入っている時間。
    # { スタッフID => [[始まり, 終わり], ...] }。その時間は、交代なしの配置の班に待機を書かない
    def lent_spans(group, staff_ids, date)
      memberships = RotationGroupStaff.where(work_date: date, staff_id: staff_ids).where.not(rotation_group_id: group.id)
                                      .pluck(:rotation_group_id, :staff_id)
      return {} if memberships.empty?

      spans = RotationGroup.where(id: memberships.map(&:first)).where.not(rotation_type: :fixed).to_h do |other|
        [ other.id, new(other, date:).time_slots.map { |a, b| [ ShiftClock.slot_minute(a), ShiftClock.slot_minute(b) ] } ]
      end
      memberships.each_with_object(Hash.new { |h, k| h[k] = [] }) do |(group_id, staff_id), result|
        result[staff_id].concat(spans.fetch(group_id, []))
      end
    end

    # 交代なしの配置の人を貸し借りしている班(交代なしの配置の班なら、その人が入っているほかの班。
    # ほかの班なら、メンバーがいる交代なしの配置の班)。どちらかを作り直したら、もう一方も作り直す
    def linked_groups(group, date)
      staff_ids = group.staffs_on(date).ids
      return [] if staff_ids.empty?

      others = RotationGroup.where(id: RotationGroupStaff.where(work_date: date, staff_id: staff_ids).where.not(rotation_group_id: group.id)
                                                         .select(:rotation_group_id))
      group.fixed? ? others.where.not(rotation_type: :fixed).to_a : others.fixed.to_a
    end

    # ローテーション(循環グループ)の班のキーか。交代ありの配置・交代なしの配置・単独で使う日はローテーションではない
    def rotation_key?(key) = key.first == "multi_post" && !key.last.to_s.start_with?("SINGLE_POST_")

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
    seat_count = role_sequence.size

    if type == "fixed"
      # ★ 追加: 固定配置には待機/休憩要員を割り当てない。必要人数を超える
      # 分がもし紛れ込んでいても、このグループの時間割には含めない
      # (build_cluster_dataのStep2で固定配置には余剰を回さないようにして
      # いるため、通常はここで削られることはない想定)
      staffs = staffs.first(role_sequence.size) unless @from_minute
    else
      # 余った人数ぶんの休憩を末尾に足す。余りが1人でも休憩にする(班をまたいで共有する班と同じ)。
      surplus_count = staffs.size - role_sequence.size
      surplus_count.times { role_sequence << { type: :rest, post: nil } }
    end

    total_roles = role_sequence.size
    # 作り直すのは first 番目のコマから(来た時刻から後だけ組み直すとき。クラスの先頭)
    first = @from_minute ? (time_slots.index { |start_time, _| ShiftClock.slot_minute(start_time) >= @from_minute } || time_slots.size) : 0
    if first.zero?
      # 一人ひとりが、ローテーション順のどこから回り始めるか。配置の画面の配置(WorkDay#assignments)があれば、
      # 最初のコマはその配置どおり(クラスの先頭の「配置どおりに始める」)。無ければ並んだ順(資格者を散らして)
      phases = assigned_phases(type, staffs, role_sequence)
      unless phases
        staffs = spread_qualified(staffs, posts, role_sequence, time_slots.size) unless type == "fixed"
        phases = staffs.each_with_index.to_h
      end
    else
      phases = type == "fixed" ? kept_seats(staffs, role_sequence) : continued_phases(staffs, role_sequence, seat_count, time_slots, first)
      staffs = staffs.select { |staff| phases.key?(staff) }
    end

    # 時間コマごとに循環（ローテーション）
    # ★ 修正: 以前は (staff_idx - slot_idx) で、時間経過とともに個々のスタッフが
    # role_sequence を「逆順」にたどってしまっていた(並び順を自由に設定できな
    # かった頃は見た目上どちら向きでも支障がなかったが、巡回順序を明示的に
    # 設定できるようにした今、「ポストA→ポストB→休憩→ポストC」と設定したら
    # 各スタッフが実際にその順番で回ってくる必要がある)。(slot_idx - staff_idx)
    # にすることで、時間が進むほどrole_sequenceを設定した順に前進するようにする。
    # コマごとの、ローテーション順どおりの役割。配置場所の必要な時間の外のコマは休憩(交代なしの配置は待機)、
    # 交代なしの配置の休憩の時間は休憩にする(クラスの先頭)
    tail = (first...time_slots.size).to_a
    slot_minutes = time_slots.map { |a, b| [ ShiftClock.slot_minute(a), ShiftClock.slot_minute(b) ] }
    break_minutes = posts.to_h { |post| [ post.id, post.break_slot_minutes(slot_minutes) ] }
    changes = ScheduleOverride.by_staff_minute(@date, staffs.map(&:id))
    # 交代なしの配置の人が、必要な時間の外にほかの班に入っている時間(クラスの先頭の「交代なしの配置の必要な時間の外」)
    lent = type == "fixed" ? self.class.lent_spans(@group, staffs.map(&:id), @date) : {}
    change_vacated = {}
    planned = tail.map do |slot_idx|
      start_time, end_time = time_slots[slot_idx]
      from, to = ShiftClock.slot_minute(start_time), ShiftClock.slot_minute(end_time)
      vacated = []
      roles = staffs.to_h do |staff|
        role_idx = (type == "fixed") ? phases[staff] : (slot_idx - phases[staff]) % total_roles
        role = role_sequence[role_idx] || { type: :rest, post: nil }
        post = role[:post] if role[:type] == :duty
        if post && !post.needed_between?(from, to)
          # 交代なしの配置は待機(休憩の数に入れない。休憩は休憩の時間で決める)、ほかは休憩。
          # 交代なしの配置の人がその時間ほかの班に入っていれば、ここには書かない(その班の時間割に出る)
          next [ staff, nil ] if lent.fetch(staff.id, []).any? { |start, finish| start < to && finish > from }

          role = { type: type == "fixed" ? :standby : :rest, post: nil }
        elsif post && break_minutes[post.id].include?(from)
          role = { type: :rest, post: nil }
        end
        # 時間割のマスの変更(休憩・必要な時間の配置場所。ScheduleOverride の先頭)。抜けた配置場所は空けたまま
        if (change = changes[[ staff.id, from ]])
          change_vacated[change] = (post if role[:type] == :duty)
          vacated << post if role[:type] == :duty
          role = change.off_duty? ? { type: change.slot_type.to_sym, post: nil, pinned: true } : { type: :duty, post: change.post, pinned: true }
        end
        [ staff, role ]
      end
      fill_by_rank!(roles, role_sequence, from, to, vacated) unless type == "fixed"
      roles
    end
    record_vacated!(change_vacated)

    # 1日の休憩のコマ数の見込み。資格者の入れ替え(place_qualified!)で休憩を移すときに、
    # 1日の休憩が多い人からだけ移す(資格者の休憩を取り上げない・休憩を偏らせない)。
    # 来た時刻から後だけ組み直すときは、残した前のコマの休憩も数える
    day_rests = Hash.new(0)
    @kept_slots.each { |slot| day_rests[slot.staff_id] += 1 unless slot.duty? }
    planned.each(&:compact!) if lent.any?
    planned.each { |roles| roles.each { |staff, role| day_rests[staff.id] += 1 unless role[:type] == :duty } }

    rows = []
    tail.each_with_index do |slot_idx, i|
      start_time, end_time = time_slots[slot_idx]
      roles = planned[i]
      # 固定配置は交代しないので入れ替えない(人の顔ぶれは自動配置で資格者を入れてある)
      place_qualified!(roles, day_rests) unless type == "fixed"

      roles.each { |staff, role| rows << slot_attributes(staff, role[:post], start_time, end_time, role[:type]) }
    end
    # コマはまとめて書く(ScheduleSlot.insert_built!)
    ScheduleSlot.insert_built!(rows.compact)
  end

  # 人が足りないコマ(クラスの先頭の「人が足りないコマ」。作り手の決め 2026-12-11 の3回目)。
  # ローテーション順で回ると、人が足りない日は空く配置場所も順に移る。先に埋める順(Post#staffing_rank)の早い配置場所が空くコマは、
  # 順の遅い配置場所の人(同じ順ならローテーション順の後ろの配置場所の人)をそこへ移す。人が足りているコマは何も変えない。
  # マスの変更で入った人は動かさず、変更で抜けて空けたままにする配置場所は埋まっているものとして数える。
  # NGペアの相手がいる配置場所へは移さない。資格者の入れ替えは、このあと(place_qualified!)
  def fill_by_rank!(roles, role_sequence, from, to, vacated)
    order = role_sequence.filter_map { |role| role[:post] if role[:type] == :duty }.uniq
    needed = role_sequence.filter_map { |role| role[:post] if role[:type] == :duty && role[:post].needed_between?(from, to) }.tally
    held = (roles.values.filter_map { |role| role[:post] if role[:type] == :duty } + vacated.compact).tally
    order.sort_by.with_index { |post, i| [ post.staffing_rank, i ] }.each do |post|
      (needed.fetch(post, 0) - held.fetch(post, 0)).times do
        donor = roles.select do |staff, role|
          role[:type] == :duty && role[:post] && !role[:pinned] && role[:post].staffing_rank > post.staffing_rank &&
            roles.none? { |other, r| other != staff && r[:type] == :duty && r[:post] == post && ng_pairs.include?([ staff.id, other.id ]) }
        end.max_by { |_, role| [ role[:post].staffing_rank, order.index(role[:post]).to_i ] }
        break unless donor

        staff, role = donor
        held[role[:post]] -= 1
        held[post] = held.fetch(post, 0) + 1
        roles[staff] = { type: :duty, post: }
      end
    end
  end

  # 配置の画面の配置(自動配置の結果か、名札を動かした結果。WorkDay#assignments)どおりに、最初のコマを始める回り始めの位置。
  # 戻り値: { スタッフ => 位置 }(コマ t の役割は role_sequence[(t - 位置) % 役割の数]。固定配置は role_sequence[位置])。
  # 配置場所ごとに、配置にいる人を、その配置場所の役割(必要人数ぶん)へ順に当てる。配置に無い人(待機から入った人など)は、
  # 残りの役割(休憩など)へ評価の順に当てる。この班の配置場所に、配置にいる人が1人もいなければ nil(今までどおり並んだ順)
  def assigned_phases(type, staffs, role_sequence)
    source = @assignments.presence || WorkDay.find_by(date: @date)&.assignments || {}
    by_post = source.to_h { |post_id, ids| [ post_id.to_s.to_i, Array(ids).map(&:to_i) ] }
    starts = {} # スタッフ => 最初のコマの役割の番号
    role_sequence.each_with_index do |role, index|
      next unless role[:type] == :duty && role[:post]

      staff = staffs.find { |s| !starts.key?(s) && by_post.fetch(role[:post].id, []).include?(s.id) }
      starts[staff] = index if staff
    end
    return nil if starts.empty?

    free = (0...role_sequence.size).reject { |index| starts.value?(index) }
    (staffs - starts.keys).zip(free).each { |staff, index| starts[staff] = index if index }
    total = role_sequence.size
    starts.transform_values { |index| type == "fixed" ? index : (-index) % total }
  end

  # マスの変更で抜けて空いた配置場所を、変更の行に書く(表で「（休憩で空き）」と出すため。ScheduleOverride の先頭)
  def record_vacated!(change_vacated)
    post_ids = @posts.map(&:id)
    change_vacated.each do |change, post|
      # この班の外の配置場所(どこにも組み込まない必要な時間の配置場所。OpenPostFiller)から抜けた変更は、そのまま残す
      next if change.vacated_post_id && !post_ids.include?(change.vacated_post_id)

      change.update_column(:vacated_post_id, post&.id) if change.vacated_post_id != post&.id
    end
  end

  # 来た時刻から後だけ組み直すときの、一人ひとりのローテーション順の位置(クラスの先頭)。
  # 戻り値: { スタッフ => 位置 }(first 番目のコマで、役割は role_sequence[(first - 位置) % 役割の数])。
  # 1. 前のコマのある人(前からいた人)は、前のコマがいちばんよく当てはまる位置を読み取る
  #    (足す前の役割の数で回していたとして。資格者の入れ替え・必要な時間の外の休憩で外れたコマがあっても、多くのコマで合う位置)。
  #    前のコマの最後の役割の続きから、足したあとの役割の数で回す
  # 2. 足した人(前のコマの無い人)は、そのコマで誰もいない役割に入る(先頭の配置場所から)
  # seat_count: 休憩の枠を足す前の役割の数(必要人数の合計と巡回順序の休憩)
  def continued_phases(staffs, role_sequence, seat_count, time_slots, first)
    kept = @kept_slots.group_by(&:staff_id).transform_values { |slots| slots.index_by(&:start_minute) }
    old, newcomers = staffs.partition { |staff| kept.key?(staff.id) }
    total = role_sequence.size
    old_total = [ seat_count, old.size ].max
    old_sequence = role_sequence.first(old_total)
    minutes = time_slots.first(first).map { |start_time, _| ShiftClock.slot_minute(start_time) }
    # 前からいた人が全員そろってからのコマで読み取る(それより前は役割の数が違うことがあるので)
    since = old.map { |staff| minutes.index { |minute| kept[staff.id].key?(minute) } || 0 }.max || 0
    window = (since...first).to_a

    scores = old.flat_map do |staff|
      (0...old_total).map do |phase|
        [ staff, phase, window.count { |i| same_role?(kept[staff.id][minutes[i]], old_sequence[(i - phase) % old_total]) } ]
      end
    end
    found = {}
    used = Set.new
    scores.each_with_index.sort_by { |(_, _, score), i| [ -score, i ] }.each do |(staff, phase, _), _|
      next if found.key?(staff) || used.include?(phase)

      found[staff] = phase
      used << phase
    end
    old.each do |staff|
      next if found.key?(staff)

      found[staff] = (0...old_total).find { |phase| !used.include?(phase) }
      used << found[staff]
    end

    phases = {}
    old.each do |staff|
      last = (first - 1 - found[staff]) % old_total # 前のコマの最後の役割
      phases[staff] = first - 1 - last
    end
    taken = phases.values.map { |phase| (first - phase) % total }
    free = (0...total).reject { |role| taken.include?(role) }
    newcomers.zip(free).each { |staff, role| phases[staff] = first - role if role }
    phases
  end

  # 固定配置で来た時刻から後だけ組み直すとき: 前からいた人は前のコマの最後の配置場所のまま。
  # 足した人は空いている配置場所へ(空いていなければ入れない。固定配置には休憩の枠を付けない)
  def kept_seats(staffs, role_sequence)
    last = @kept_slots.group_by(&:staff_id).transform_values { |slots| slots.max_by(&:start_minute) }
    seats = {}
    ordered = staffs.sort_by { |staff| last.key?(staff.id) ? 0 : 1 }
    ordered.each do |staff|
      slot = last[staff.id]
      index = (0...role_sequence.size).find { |i| !seats.value?(i) && slot&.duty? && role_sequence[i][:post]&.id == slot.post_id }
      seats[staff] = index if index
    end
    ordered.each do |staff|
      next if seats.key?(staff)

      index = (0...role_sequence.size).find { |i| !seats.value?(i) }
      seats[staff] = index if index
    end
    seats
  end

  def same_role?(slot, role)
    return false unless slot && role

    role[:type] == :duty ? slot.duty? && slot.post_id == role[:post]&.id : !slot.duty?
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
  # NGペアが同じ配置場所になる入れ替えはしない
  def place_qualified!(roles, day_rests)
    return if qualification_requirements.empty?

    roles.size.times do
      swap = qualified_swap(roles, day_rests)
      break unless swap

      a, b = swap
      if roles[a][:type] == :duty && roles[b][:type] != :duty
        day_rests[a.id] += 1
        day_rests[b.id] -= 1
      end
      roles[a], roles[b] = roles[b], roles[a]
    end
  end

  def qualified_swap(roles, rests)
    shortage = qualification_shortage(roles)
    return if shortage.zero?

    # マスの変更で決めた人は動かさない
    movable = roles.keys.reject { |staff| roles[staff][:pinned] }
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

  # この班のコマの刻み。時間割を作る範囲(RotationGroup#schedule_window。ほかの班が受け持たない時間は現場の始業〜終業まで。
  # 作り手の決め 2026-12-11 案2・案D)を、基本の交代時間(そのコマだけ交代時間を変えた分は
  # RotationGroupTimeRule の間隔)で区切る。
  # 夜勤(終業が始業以前)は翌日の終業までを区切る(決まりは ShiftClock の先頭)。
  # 例: 22:00〜翌6:00 の60分交代 → 22:00-23:00 … 翌05:00-翌06:00 の8コマ。
  # 仮眠などで長いコマが要るときは、そのコマだけ交代時間を変える(例: 翌02:00 から180分)
  def calculate_time_slots
    slots = []

    # 勤務日の0時からの分で数える(翌日の時刻は 24時間 = 1440分 を足した分)
    day_minute = ->(time, ending: false) { @group.start_time ? @group.day_minute(time, ending:) : ShiftClock.minutes(time) }
    current, end_m = @group.schedule_window(@date) || [ ShiftClock.minutes("08:00"), ShiftClock.minutes("17:00") ]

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
