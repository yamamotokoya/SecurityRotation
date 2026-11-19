require "test_helper"

# 名札のドラッグ(drag_controller.js)の決まりのうち、壊すと現場で気づきにくいもの。JS はテストで動かせないので、
# 書き方が残っているかを見る(本番で起きたこと: 待機の欄から動かすと名前が縦書きで画面の左に寄る／
# 時間割の［編集する］で名札を入れ替えられない)
class DragRulesTest < ActiveSupport::TestCase
  JS = Rails.root.join("app/javascript/controllers/drag_controller.js").read
  CSS = Rails.root.join("app/assets/stylesheets/application.css").read

  test "指の下に付いてくる名札の写しは body に置く" do
    assert_match(/fallbackOnBody: true/, JS)
  end

  test "動かしている名札を、写しを作る前に隠さない(隠すと写しの幅が0になり、縦書きで左端に出る)" do
    assert_no_match(/\.sortable-ghost\s*\{\s*display:\s*none/, CSS)
    assert_no_match(/>\s*\.sortable-ghost[^{]*\{\s*display:\s*none/, CSS)
  end

  test "待機の欄と時間割の表には名札を入れず、指(マウス)の下の名札で入れ替えの相手を決める" do
    assert_match(/if \(this\.pointerSwapSelector\(\)\) return false/, JS)
    assert_match(/if \(this\.isHoverList\(evt\.to\)\) return false/, JS)
    assert_match(/elementFromPoint/, JS)
  end
end
