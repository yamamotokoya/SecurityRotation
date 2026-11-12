import { Controller } from "@hotwired/stimulus"

// 送り終えたら欄を空にする。トラブル報告のコメント欄は、ほかの人の書き込みで画面が新しくなっても
// 書きかけが消えないよう data-turbo-permanent にしているので、自分が送ったときは自分で空にする
export default class extends Controller {
  reset(event) {
    if (event.detail.success) this.element.reset()
  }
}
