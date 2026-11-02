# はじめて使う人が、すぐに「1クリックで時間割」を体験できるサンプルデータ。
# 配置場所もスタッフも空のときだけ入れられ、あとでまとめて消せる
# (作ったデータには sample: true の印を付ける)。開発用のデモデータ
# (db/seeds.rb)もこれを使う。
class SampleData
  POSTS = [
    { name: "正門", required_count: 1, rotation_type: "multi_post", rotation_group_code: "正門・東口" },
    { name: "東口", required_count: 1, rotation_type: "multi_post", rotation_group_code: "正門・東口" },
    { name: "駐車場", required_count: 1, rotation_type: "single_post" },
    { name: "モニター室", required_count: 1, rotation_type: "fixed" }
  ].freeze

  STAFFS = [
    [ "D001", "佐藤 一郎", "社員" ], [ "D002", "鈴木 花子", "社員" ], [ "D003", "高橋 健", "アルバイト" ],
    [ "D004", "田中 美咲", "アルバイト" ], [ "D005", "伊藤 大輔", "アルバイト" ], [ "D006", "渡辺 さくら", "アルバイト" ],
    [ "D007", "山本 翔", "アルバイト" ]
  ].freeze

  QUALIFICATION = "施設警備2級".freeze
  TEMPLATE = "平日".freeze

  # サンプルの配置場所から一括生成で作られるローテーショングループの名前
  GROUP_NAMES = (POSTS.map { |p| p[:rotation_group_code] || p[:name] } + POSTS.map { |p| p[:name] }).uniq.freeze

  def self.loadable?
    !Post.exists? && !Staff.in_current_site.exists?
  end

  def self.loaded?
    Post.where(sample: true).exists? || Staff.in_current_site.where(sample: true).exists?
  end

  # date の日と翌日を「必要」「出勤」にして入れる。入れられないときは false
  def self.load!(date, force: false)
    return false unless force || loadable?

    ActiveRecord::Base.transaction do
      posts = POSTS.map do |attrs|
        Post.find_or_create_by!(name: attrs[:name]) { |post| post.assign_attributes(attrs.merge(sample: true)) }
      end
      staffs = STAFFS.map do |number, name, type|
        Staff.find_or_create_by!(employee_number: number) { |staff| staff.assign_attributes(name:, staff_type: type, sample: true) }
          .tap(&:join_current_site!)
      end

      [ date, date + 1 ].each do |day|
        posts.each { |post| post.post_activations.find_or_create_by!(active_date: day) }
      end
      staffs.first(6).each { |staff| staff.work_histories.find_or_create_by!(work_date: date) }
      staffs.last(5).each { |staff| staff.work_histories.find_or_create_by!(work_date: date + 1) }

      license = Qualification.find_or_create_by!(name: QUALIFICATION) { |q| q.sample = true }
      [ staffs[0], staffs[3] ].each { |staff| staff.staff_qualifications.find_or_create_by!(qualification: license) }
      posts.last.post_qualification_requirements.find_or_create_by!(qualification: license) { |req| req.required_count = 1 }

      DayTemplate.find_or_create_by!(name: TEMPLATE) do |template|
        template.sample = true
        template.post_ids = posts.map(&:id)
      end
    end
    true
  end

  # サンプルの印が付いたデータだけを消す。ユーザーが自分で登録したものは残す
  def self.clear!
    ActiveRecord::Base.transaction do
      post_ids = Post.where(sample: true).ids
      staff_ids = Staff.in_current_site.where(sample: true).ids

      Post.where(id: post_ids).destroy_all
      # サンプルのスタッフは会社の名簿にいる。ほかの現場でもサンプルを使っていれば、この現場から外すだけにする
      Staff.where(id: staff_ids).find_each do |staff|
        staff.leave_current_site!
        staff.destroy if staff.site_staffs.none?
      end
      Qualification.where(sample: true).destroy_all unless Staff.where(sample: true).exists?
      DayTemplate.where(sample: true).destroy_all

      # サンプルの配置場所のために作られたグループで、担当ポストもコマも
      # 残っていないものだけを消す(ユーザーが作ったグループは消さない)
      RotationGroup.where(name: GROUP_NAMES).where.missing(:rotation_group_posts).find_each do |group|
        group.destroy unless group.schedule_slots.exists?
      end

      WorkDay.find_each { |work_day| remove_ids_from_work_day!(work_day, post_ids, staff_ids) }
    end
  end

  def self.remove_ids_from_work_day!(work_day, post_ids, staff_ids)
    post_keys = post_ids.map(&:to_s)
    assignments = work_day.assignments.except(*post_keys).transform_values { |ids| Array(ids).map(&:to_i) - staff_ids }
    notes = work_day.assignment_notes.except(*post_keys).transform_values do |n|
      n.merge("reasons" => (n["reasons"] || {}).except(*staff_ids.map(&:to_s)))
    end
    unassigned = work_day.unassigned_staff_ids.map(&:to_i) - staff_ids
    work_day.update!(assignments:, assignment_notes: notes, unassigned_staff_ids: unassigned)
  end
  private_class_method :remove_ids_from_work_day!
end
