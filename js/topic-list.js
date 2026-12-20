// 탐구 주제 목록 그리기 (첫 화면 탭과 작성 중 대화상자에서 같이 쓴다)
(function () {
  const LEVEL = { 1: "쉬움", 2: "보통", 3: "도전" };
  const state = { subject: "", level: "" };

  function el(tag, cls, text) {
    const n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text != null) n.textContent = text;
    return n;
  }
  // "글 $수식$ 글" → 글은 그대로, 수식은 MathLive 로
  function rich(tag, cls, text) {
    const n = el(tag, cls ? cls + " rich" : "rich");
    text.split("$").forEach((part, i) => {
      if (i % 2 === 0) return n.append(document.createTextNode(part));
      const m = el("span", "topic-math");
      m.innerHTML = window.Ed.latexMarkup(part);
      m.setAttribute("role", "img");
      m.setAttribute("aria-label", "수식 " + part);
      n.append(m);
    });
    return n;
  }

  function card(t, onPick) {
    const d = el("details", "topic");
    const s = el("summary");
    const meta = el("div", "topic-meta");
    meta.append(el("span", "level level-" + t.level, LEVEL[t.level]), el("span", null, t.unit));
    s.append(meta, el("div", "topic-name", t.title), el("p", "topic-intro", t.intro), el("span", "topic-more"));
    const b = el("div", "topic-body");
    b.append(el("h4", null, "쓰는 수학 개념"));
    const cs = el("div", "topic-concepts");
    t.concepts.forEach((c) => cs.append(rich("span", "chip", c)));
    b.append(cs, el("h4", null, "이렇게 해 보세요"));
    const ol = el("ol");
    t.steps.forEach((x) => ol.append(rich("li", "", x)));
    b.append(ol, rich("p", "topic-idea", "더 생각해 보기: " + t.more));
    if (onPick) {
      const btn = el("button", "btn btn-primary", "이 주제 고르기");
      btn.type = "button";
      btn.addEventListener("click", () => onPick(t));
      b.append(btn);
    }
    d.append(s, b);
    return d;
  }

  function mount(root, onPick) {
    root.replaceChildren();
    const bar = el("div", "topic-filter");
    const list = el("div");
    const paint = () => {
      bar.querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(state[b.dataset.k] === b.dataset.v)));
      list.replaceChildren();
      ["공통수학1", "공통수학2"].forEach((sub) => {
        const items = window.TOPICS.filter((t) => t.subject === sub && (!state.subject || state.subject === sub) && (!state.level || String(t.level) === state.level));
        if (!items.length) return;
        const g = el("div", "topic-grid");
        items.forEach((t) => g.append(card(t, onPick)));
        list.append(el("h3", "topic-subject", `${sub} (${items.length}개)`), g);
      });
    };
    [["subject", "", "전체"], ["subject", "공통수학1", "공통수학1"], ["subject", "공통수학2", "공통수학2"], ["level", "1", "쉬움"], ["level", "2", "보통"], ["level", "3", "도전"]].forEach(([k, v, label]) => {
      const b = el("button", null, label);
      b.type = "button";
      b.dataset.k = k;
      b.dataset.v = v;
      b.addEventListener("click", () => {
        if (k === "level") state.level = state.level === v ? "" : v; // 한 번 더 누르면 풀림
        else {
          state.subject = v;
          if (!v) state.level = "";
        }
        paint();
      });
      bar.append(b);
    });
    root.append(bar, list);
    paint();
  }

  window.TopicList = { mount };
})();
