require "application_system_test_case"
# 一時的: ログインのあと8秒間、押した操作が届くかを数える。取り込む前に消す
class TmpProbeTest < ApplicationSystemTestCase
  test "probe" do
    log_in_as users(:one)
    b = page.driver.browser
    sleep 3 # 移動せずに待ち、警告が出る時間を空ける
    t0 = Time.now
    marks = +""
    first_lost = nil
    n = 0
    while Time.now - t0 < 2
      visit(staffs_path) if n == 8
      n += 1
      b.execute_script("window.__hit=0; addEventListener('click',e=>{window.__hit=1;e.preventDefault()},true)")
      b.find_element(css: ".site-footer a").click
      sleep 0.1
      hit = b.execute_script("return window.__hit") == 1
      first_lost ||= (Time.now - t0).round(1) unless hit
      marks << (hit ? "o" : "x")
    end
    File.write("probe.txt", "lost=#{marks.count("x")}/#{marks.size} first_lost=#{first_lost.inspect}s #{marks}")
  end
end
