require "test_helper"

# 資格だけのページを無くし、配置場所・スタッフの登録・編集でその場で登録する(2026-12-04 本番の画面の見直し 13。Qualification の先頭)
class QualificationInlineTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  def org_qualifications = Qualification.unscoped.where(organization_id: organizations(:one).id)

  def post_params(name, rows)
    { post: { name:, required_count: 1, min_a_count: 0, rotation_type: "single_post",
              post_qualification_requirements_attributes: rows } }
  end

  test "資格だけのページとメニューは無い" do
    assert_not Rails.application.routes.url_helpers.method_defined?(:qualifications_path)
    get manage_posts_url
    assert_select "a", text: "資格", count: 0
    assert_select ".nav-settings-panel a", text: "資格", count: 0
  end

  test "配置場所の登録で、新しい資格の名前を入れるとその場で登録され、同じ名前(前後の空白つき)は同じ資格になる" do
    assert_difference -> { org_qualifications.count }, 1 do
      post posts_url, params: post_params("北門", { "0" => { qualification_name: "　施設警備2級 ", required_count: 2 } })
    end
    gate = Post.find_by!(name: "北門")
    license = org_qualifications.find_by!(name: "施設警備2級")
    assert_equal [ [ license.id, 2 ] ], gate.post_qualification_requirements.pluck(:qualification_id, :required_count)

    assert_no_difference -> { org_qualifications.count } do
      post posts_url, params: post_params("南門", { "0" => { qualification_name: "施設警備2級", required_count: 1 } })
    end
    assert_equal [ license.id ], Post.find_by!(name: "南門").post_qualification_requirements.pluck(:qualification_id)

    get edit_post_url(gate)
    assert_select "input[name=?][value=?][list=qualification-name-options]", "post[post_qualification_requirements_attributes][0][qualification_name]", "施設警備2級"
    assert_select "datalist#qualification-name-options option[value=?]", "施設警備2級"
  end

  test "配置場所の編集で資格を登録できなかったときは、保存せず理由を出す(黙って条件を消さない)" do
    gate = Post.find_by!(name: (post posts_url, params: post_params("東門", {}); "東門"))
    failed = Qualification.new(name: "登録できない資格")
    failed.errors.add(:base, "上限です")
    Qualification.stub(:named, failed) do
      patch post_url(gate), params: post_params("東門", { "0" => { qualification_name: "登録できない資格", required_count: 1 } })
    end
    assert_response :unprocessable_entity
    assert_match "資格「登録できない資格」を登録できませんでした", response.body
    assert_empty gate.reload.post_qualification_requirements
  end

  test "資格の名前を消すと条件が外れ、どこにも付いていない資格は消える。ほかの会社の資格には触れない" do
    other_license = Qualification.unscoped.create!(organization: organizations(:other), name: "使っていない資格")
    post posts_url, params: post_params("北門", { "0" => { qualification_name: "普通救命講習", required_count: 1 } })
    gate = Post.find_by!(name: "北門")
    requirement = gate.post_qualification_requirements.first

    patch post_url(gate), params: { post: { post_qualification_requirements_attributes: { "0" => { id: requirement.id, qualification_name: "" } } } }
    assert_redirected_to manage_posts_url
    assert_empty gate.reload.post_qualification_requirements
    assert_not org_qualifications.exists?(name: "普通救命講習")
    assert Qualification.unscoped.exists?(other_license.id)
  end

  test "配置場所を削除すると、その配置場所にだけ付いていた資格は消える。スタッフが持っている資格は残る" do
    post posts_url, params: post_params("北門", { "0" => { qualification_name: "フォークリフト", required_count: 1 },
                                                  "1" => { qualification_name: "普通救命講習", required_count: 1 } })
    gate = Post.find_by!(name: "北門")
    staffs(:one).qualifications << org_qualifications.find_by!(name: "普通救命講習")

    delete post_url(gate)
    assert_equal [ "普通救命講習" ], org_qualifications.pluck(:name)
  end

  test "スタッフの編集で、持っている資格に印を付け、新しい資格もその場で足せる。外すと使われていない資格は消える" do
    license = Qualification.create!(name: "施設警備2級")
    staffs(:two).qualifications << license # 外しても、ほかの人が持っていれば残る
    staff = staffs(:one)

    get edit_staff_url(staff)
    assert_select "input[type=checkbox][name=?][value=?]", "staff[qualification_ids][]", license.id.to_s
    assert_select "input[name=?]", "staff[new_qualification_names]"

    patch staff_url(staff), params: { staff: { qualification_ids: [ "", license.id ], new_qualification_names: "普通救命講習、 施設警備2級 ,フォークリフト" } }
    assert_redirected_to manage_staffs_path
    assert_equal %w[フォークリフト 施設警備2級 普通救命講習], staff.reload.qualifications.order(:name).pluck(:name)
    assert_equal 1, org_qualifications.where(name: "施設警備2級").count

    patch staff_url(staff), params: { staff: { qualification_ids: [ "", license.id ] } }
    assert_equal [ "施設警備2級" ], staff.reload.qualifications.pluck(:name)
    assert_equal [ "施設警備2級" ], org_qualifications.pluck(:name)
  end

  test "資格が1つも無いときも、スタッフの登録で資格の名前を入れられる" do
    org_qualifications.destroy_all
    get new_staff_url
    assert_select "input[type=checkbox][name=?]", "staff[qualification_ids][]", count: 0
    assert_select "label", text: "資格の名前（なくてもよい）"

    post staffs_url, params: { staff: { name: "新しい人", new_qualification_names: "普通救命講習" } }
    assert_equal [ "普通救命講習" ], Staff.find_by!(name: "新しい人").qualifications.pluck(:name)
  end

  test "名簿から消すと、その人だけが持っていた資格は消える" do
    staff = staffs(:one)
    staff.qualifications << Qualification.create!(name: "フォークリフト")

    delete organization_staff_url(staff), params: { reason: "mistake" }
    assert_not org_qualifications.exists?(name: "フォークリフト")
  end
end
