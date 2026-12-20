// 답안 자료 구조, 작성 정도 계산, 보기·PDF용 답안지 그리기
(function () {
  const Sheet = (window.Sheet = {});

  Sheet.TITLE = "공통수학 주제탐구";
  // 1번(탐구 주제)은 주제·단원 칸, 2~7번은 서식 입력칸
  Sheet.QUESTIONS = [
    { key: "reason", label: "고른 이유", guide: "왜 이 주제가 궁금했나요? 답이 어떻게 나올지 미리 예상해 보세요.", ph: "예: 매점에서 값을 내리면 정말 더 많이 버는지 궁금했다. 내 예상은 …" },
    { key: "concepts", label: "필요한 수학 개념", guide: "사용할 개념이나 공식을 쓰고, 친구에게 알려 주듯 쉽게 설명해 보세요.", ph: "예: 이차함수의 최댓값은 꼭짓점에서 구할 수 있다. ∑ 수식 버튼을 써 보세요." },
    { key: "process", label: "탐구 과정", guide: "내가 정한 값이나 조건을 쓰고, 식·표·그림으로 풀어 보세요. 그림이나 손으로 푼 것은 사진으로 올려도 돼요.", ph: "예: 처음 가격을 2000원, 팔린 개수를 60개로 정했다. …", photos: true },
    { key: "result", label: "알게 된 것", guide: "결과는 무엇인가요? 처음 예상과 같았나요, 달랐나요?", ph: "예: 계산해 보니 답은 …였다. 처음 예상과 비교하면 …" },
    { key: "use", label: "생활 속 활용과 아쉬운 점", guide: "어디에 쓸 수 있나요? 실제와 다를 수 있는 점은 무엇인가요?", ph: "예: 바자회 가격을 정할 때 쓸 수 있다. 하지만 실제로는 …" },
    { key: "feel", label: "느낀 점", guide: "어려웠던 점과 더 알아보고 싶은 것을 써 보세요.", ph: "예: 식을 세우는 것이 어려웠지만 …" },
  ];
  Sheet.TOTAL = Sheet.QUESTIONS.length + 1;

  Sheet.topicById = (id) => (window.TOPICS || []).find((t) => t.id === id) || null;

  Sheet.empty = function () {
    const answers = {};
    Sheet.QUESTIONS.forEach((q) => (answers[q.key] = ""));
    return { v: 1, topicId: "", title: "", unit: "", answers };
  };

  Sheet.normalize = function (c) {
    const e = Sheet.empty();
    if (!c || typeof c !== "object") return e;
    ["topicId", "title", "unit"].forEach((k) => {
      if (typeof c[k] === "string") e[k] = c[k].slice(0, 80);
    });
    const a = c.answers && typeof c.answers === "object" ? c.answers : {};
    Sheet.QUESTIONS.forEach((q) => {
      if (typeof a[q.key] === "string") e.answers[q.key] = a[q.key];
    });
    return e;
  };

  // 작성 정도: 문항마다 썼는지(1번은 주제 이름과 단원을 모두 썼는지)
  Sheet.progress = function (content, imageCount) {
    const c = Sheet.normalize(content);
    const done = [!!c.title.trim() && !!c.unit.trim()].concat(
      Sheet.QUESTIONS.map((q) => window.Ed.isFilled(c.answers[q.key]) || (!!q.photos && imageCount > 0))
    );
    const count = done.filter(Boolean).length;
    return { title: c.title.trim(), done, count, complete: count === done.length };
  };

  const fmt = (iso) => {
    if (!iso) return "-";
    const d = new Date(iso);
    const p = (n) => String(n).padStart(2, "0");
    return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
  };
  Sheet.fmt = fmt;

  function el(tag, cls, text) {
    const n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text != null) n.textContent = text;
    return n;
  }

  // student: {student_id, name, updated_at, content}, images: [{id,data}]
  Sheet.renderPaper = function (student, images) {
    const c = Sheet.normalize(student.content);
    const paper = el("div", "paper");
    const title = el("div", "paper-title");
    title.append(el("h1", null, Sheet.TITLE + " 보고서"));
    const who = el("div", "paper-who");
    who.append(el("div", null, `${student.school ? "학교 " + student.school + "   " : ""}학번 ${student.student_id}   이름 ${student.name}`));
    who.append(el("div", null, `마지막 수정 ${fmt(student.updated_at)}`));
    title.append(who);
    paper.append(title);

    paper.append(el("div", "paper-band", "1. 탐구 주제"));
    const b = el("div", "paper-box");
    b.append(el("div", "paper-topic", c.title.trim() || "(주제 이름 없음)"));
    const ref = Sheet.topicById(c.topicId);
    b.append(el("div", "paper-check", `관련 단원: ${c.unit.trim() || "(작성하지 않음)"}${ref ? "   ·   참고한 주제: " + ref.title : ""}`));
    paper.append(b);

    Sheet.QUESTIONS.forEach((q, i) => {
      paper.append(el("div", "paper-band", `${i + 2}. ${q.label}`));
      const box = el("div", "paper-box");
      const hasPhotos = q.photos && images && images.length;
      if (window.Ed.isFilled(c.answers[q.key])) {
        const d = el("div");
        window.Ed.renderInto(d, c.answers[q.key]);
        box.append(d);
      } else if (!hasPhotos) box.append(el("div", "paper-empty", "(작성하지 않음)"));
      if (hasPhotos) {
        const g = el("div", "paper-photos");
        images.forEach((im) => {
          const img = el("img");
          img.src = im.data;
          img.alt = "탐구 과정 사진";
          g.append(img);
        });
        box.append(g);
      }
      paper.append(box);
    });
    return paper;
  };
})();
