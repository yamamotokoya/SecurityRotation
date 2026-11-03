require "test_helper"

class NgPairsOnStaffEditTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @staff = staffs(:one)
    @partner = staffs(:two)
  end

  test "the staff edit page can add an NG pair and comes back to the same page" do
    assert_difference("NgPair.count") do
      post ng_pairs_url, params: { return_to_staff_id: @staff.id, ng_pair: { staff_id: @staff.id, ng_staff_id: @partner.id, reason: "口論あり" } }
    end
    assert_redirected_to edit_staff_url(@staff)

    get edit_staff_url(@staff)
    assert_select ".ng-pair-list li", text: /#{@partner.name}.*口論あり/m
  end

  test "a pair registered the other way round shows on the edit page and can be removed from there" do
    pair = NgPair.create!(staff: @partner, ng_staff: @staff)

    get edit_staff_url(@staff)
    assert_select ".ng-pair-list li", 1
    assert_select "select[name='ng_pair[ng_staff_id]'] option[value=?]", @partner.id.to_s, count: 0

    assert_difference("NgPair.count", -1) do
      delete ng_pair_url(pair), params: { return_to_staff_id: @staff.id }
    end
    assert_redirected_to edit_staff_url(@staff)
  end

  test "the same two people cannot be registered again the other way round" do
    NgPair.create!(staff: @partner, ng_staff: @staff)

    assert_no_difference("NgPair.count") do
      post ng_pairs_url, params: { return_to_staff_id: @staff.id, ng_pair: { staff_id: @staff.id, ng_staff_id: @partner.id } }
    end
    assert_redirected_to edit_staff_url(@staff)
    assert_equal "この2人はすでにNGペアとして登録されています", flash[:alert]
  end

  test "a staff member who is not in this site cannot be made an NG pair" do
    outsider = Current.set(site: sites(:two)) { Staff.create!(name: "別現場の人") }

    assert_no_difference("NgPair.count") do
      post ng_pairs_url, params: { return_to_staff_id: @staff.id, ng_pair: { staff_id: @staff.id, ng_staff_id: outsider.id } }
    end
    assert_equal "この現場のスタッフ同士だけをNGペアにできます", flash[:alert]
  end
end
