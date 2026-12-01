import { Controller } from "@hotwired/stimulus";

// Adds a blank row to the services form for another additional detail. Each
// row gets its own index, so its name and what it says are sent together.
export default class extends Controller {
  static targets = ["rows", "template"];

  add() {
    const index = `${Date.now()}`;
    this.rowsTarget.insertAdjacentHTML(
      "beforeend",
      this.templateTarget.innerHTML.replaceAll("NEW_ROW", index),
    );
    this.rowsTarget.lastElementChild.querySelector("input")?.focus();
  }
}
