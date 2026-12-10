const DAYS = [
  ["mon", "Понедельник"],
  ["tue", "Вторник"],
  ["wed", "Среда"],
  ["thu", "Четверг"],
  ["fri", "Пятница"],
  ["sat", "Суббота"],
  ["sun", "Воскресенье"],
];

const state = {
  recipes: [],
  tag: null,
  search: "",
  editing: null,
  week: isoWeek(new Date()),
  menu: { days: {} },
};

const $ = (sel) => document.querySelector(sel);

async function api(path, options = {}) {
  const res = await fetch(path, {
    headers: { "Content-Type": "application/json" },
    ...options,
  });
  if (res.status === 204) return null;
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    const detail = typeof data.detail === "string" ? data.detail : JSON.stringify(data.detail ?? data);
    throw new Error(detail || `HTTP ${res.status}`);
  }
  return data;
}

function toast(text, isError = false) {
  const el = $("#toast");
  el.textContent = text;
  el.style.borderColor = isError ? "rgba(248,113,113,.6)" : "";
  el.classList.remove("hidden");
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => el.classList.add("hidden"), 3200);
}

function isoWeek(date) {
  const target = new Date(Date.UTC(date.getFullYear(), date.getMonth(), date.getDate()));
  const dayNum = (target.getUTCDay() + 6) % 7;
  target.setUTCDate(target.getUTCDate() - dayNum + 3);
  const firstThursday = new Date(Date.UTC(target.getUTCFullYear(), 0, 4));
  const week = 1 + Math.round(((target - firstThursday) / 86400000 - 3 + ((firstThursday.getUTCDay() + 6) % 7)) / 7);
  return `${target.getUTCFullYear()}-W${String(week).padStart(2, "0")}`;
}

/* ---------- рецепты ---------- */

function renderTagFilter() {
  const tags = [...new Set(state.recipes.flatMap((r) => r.tags || []))].sort();
  const box = $("#tag-filter");
  box.innerHTML = "";
  if (!tags.length) return;
  for (const tag of tags) {
    const chip = document.createElement("button");
    chip.className = `chip${state.tag === tag ? " active" : ""}`;
    chip.textContent = tag;
    chip.onclick = () => {
      state.tag = state.tag === tag ? null : tag;
      renderTagFilter();
      renderRecipes();
    };
    box.appendChild(chip);
  }
}

function renderRecipes() {
  const box = $("#recipes");
  const needle = state.search.trim().toLowerCase();
  const items = state.recipes.filter((r) => {
    if (state.tag && !(r.tags || []).includes(state.tag)) return false;
    if (!needle) return true;
    return (
      r.title.toLowerCase().includes(needle) ||
      (r.description || "").toLowerCase().includes(needle) ||
      (r.tags || []).some((t) => t.toLowerCase().includes(needle))
    );
  });

  box.innerHTML = "";
  $("#recipes-empty").classList.toggle("hidden", items.length > 0 || state.recipes.length === 0);
  if (state.recipes.length === 0) $("#recipes-empty").classList.remove("hidden");

  for (const recipe of items) {
    const card = document.createElement("article");
    card.className = "card";
    const tags = (recipe.tags || []).map((t) => `<span class="tag">${escapeHtml(t)}</span>`).join("");
    card.innerHTML = `
      <h3>${escapeHtml(recipe.title)}</h3>
      <p>${escapeHtml(recipe.description || "Без описания")}</p>
      <div class="tags">${tags}</div>
      <div class="meta">
        <span>⏱ ${recipe.time_min} мин</span>
        <span>🍽 ${recipe.servings} порц.</span>
        <span>🥕 ${(recipe.ingredients || []).length} ингр.</span>
      </div>`;
    card.onclick = () => openEditor(recipe);
    box.appendChild(card);
  }
}

function escapeHtml(value) {
  return String(value ?? "").replace(/[&<>"']/g, (c) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  }[c]));
}

async function loadRecipes() {
  state.recipes = await api("/api/recipes");
  renderTagFilter();
  renderRecipes();
  renderMenuDays();
}

/* ---------- редактор рецепта ---------- */

function ingredientRow(value = {}) {
  const row = document.createElement("div");
  row.className = "ingredient-row";
  row.innerHTML = `
    <input class="ing-name" placeholder="Название" value="${escapeHtml(value.name || "")}">
    <input class="ing-qty" placeholder="кол-во" value="${value.qty ?? ""}">
    <input class="ing-unit" placeholder="ед. изм." value="${escapeHtml(value.unit || "")}">
    <button type="button" class="icon" title="Убрать">✕</button>`;
  row.querySelector("button").onclick = () => row.remove();
  return row;
}

function openEditor(recipe = null) {
  state.editing = recipe;
  $("#modal-title").textContent = recipe ? "Рецепт" : "Новый рецепт";
  const form = $("#recipe-form");
  form.reset();
  $("#btn-delete").classList.toggle("hidden", !recipe);

  const ingBox = $("#ingredients");
  ingBox.innerHTML = "";
  const ingredients = recipe?.ingredients?.length ? recipe.ingredients : [{}];
  ingredients.forEach((ing) => ingBox.appendChild(ingredientRow(ing)));

  if (recipe) {
    form.title.value = recipe.title;
    form.description.value = recipe.description || "";
    form.tags.value = (recipe.tags || []).join(", ");
    form.servings.value = recipe.servings;
    form.time_min.value = recipe.time_min;
    form.steps.value = (recipe.steps || []).join("\n");
  }
  $("#modal").classList.remove("hidden");
  setTimeout(() => form.title.focus(), 30);
}

function closeEditor() {
  $("#modal").classList.add("hidden");
  state.editing = null;
}

async function submitRecipe(event) {
  event.preventDefault();
  const form = event.target;
  const submitBtn = form.querySelector('button[type="submit"]');
  // Защита от двойного клика: без этого два быстрых нажатия создают два рецепта.
  if (submitBtn?.disabled) return;
  if (submitBtn) submitBtn.disabled = true;
  const tags = form.tags.value.split(",").map((t) => t.trim()).filter(Boolean);
  const ingredients = [...document.querySelectorAll("#ingredients .ingredient-row")]
    .map((row) => ({
      name: row.querySelector(".ing-name").value.trim(),
      qty: row.querySelector(".ing-qty").value ? Number(row.querySelector(".ing-qty").value) : null,
      unit: row.querySelector(".ing-unit").value.trim() || null,
    }))
    .filter((ing) => ing.name);

  const body = {
    title: form.title.value.trim(),
    description: form.description.value.trim(),
    tags,
    servings: Number(form.servings.value),
    time_min: Number(form.time_min.value),
    ingredients,
    steps: form.steps.value.split("\n").map((s) => s.trim()).filter(Boolean),
  };

  if (!body.title) {
    toast("Укажите название рецепта", true);
    if (submitBtn) submitBtn.disabled = false;
    return;
  }

  const editingId = state.editing?.id;
  // Окно закрываем сразу по нажатию «Сохранить», не дожидаясь ответа API:
  // иначе на медленном YDB модалка висит открытой и хочется нажать ещё раз.
  closeEditor();
  toast(editingId ? "Сохраняю изменения…" : "Сохраняю рецепт…");
  try {
    if (editingId) {
      await api(`/api/recipes/${editingId}`, { method: "PUT", body: JSON.stringify(body) });
      toast("Рецепт обновлён");
    } else {
      await api("/api/recipes", { method: "POST", body: JSON.stringify(body) });
      toast("Рецепт добавлен");
    }
    await loadRecipes();
  } catch (err) {
    toast(`Ошибка: ${err.message}`, true);
  } finally {
    if (submitBtn) submitBtn.disabled = false;
  }
}

async function deleteRecipe() {
  if (!state.editing) return;
  if (!confirm(`Удалить «${state.editing.title}»?`)) return;
  try {
    await api(`/api/recipes/${state.editing.id}`, { method: "DELETE" });
    toast("Рецепт удалён");
    closeEditor();
    await loadRecipes();
  } catch (err) {
    toast(`Ошибка: ${err.message}`, true);
  }
}

/* ---------- меню ---------- */

function renderMenuDays() {
  const box = $("#menu-days");
  box.innerHTML = "";
  const options = state.recipes
    .map((r) => `<option value="${r.id}">${escapeHtml(r.title)}</option>`)
    .join("");

  for (const [key, label] of DAYS) {
    const day = state.menu.days[key] || {};
    const wrap = document.createElement("div");
    wrap.className = "menu-day";
    wrap.innerHTML = `
      <strong>${label}</strong>
      <div>
        <select multiple size="4">${options}</select>
        <div class="hint">Ctrl/Cmd + клик — выбрать несколько блюд</div>
      </div>`;
    const select = wrap.querySelector("select");
    [...select.options].forEach((opt) => {
      opt.selected = (day.recipe_ids || []).includes(opt.value);
    });
    select.dataset.day = key;
    box.appendChild(wrap);
  }
}

function collectMenu() {
  const days = {};
  for (const select of document.querySelectorAll("#menu-days select")) {
    const key = select.dataset.day;
    const ids = [...select.selectedOptions].map((o) => o.value);
    const dishes = ids.map((id) => state.recipes.find((r) => r.id === id)?.title).filter(Boolean);
    days[key] = { recipe_ids: ids, dishes };
  }
  return days;
}

async function loadMenu() {
  try {
    state.menu = await api(`/api/menu/${state.week}`);
  } catch {
    state.menu = { days: {} };
  }
  renderMenuDays();
}

async function saveMenu() {
  try {
    const days = collectMenu();
    await api(`/api/menu/${state.week}`, { method: "PUT", body: JSON.stringify({ days }) });
    state.menu = { days };
    toast("Меню сохранено");
  } catch (err) {
    toast(`Ошибка: ${err.message}`, true);
  }
}

async function makePdf() {
  const box = $("#pdf-result");
  box.classList.add("hidden");
  $("#btn-pdf").disabled = true;
  try {
    await saveMenu();
    const report = await api(`/api/menu/${state.week}/purchases`, {
      method: "POST",
      body: JSON.stringify({ week: state.week }),
    });
    box.innerHTML = `Список покупок готов: <a href="${report.url}" target="_blank" rel="noopener">открыть PDF</a>
      <div class="hint">${report.items.length} позиций · ссылка живёт ограниченное время</div>`;
    box.classList.remove("hidden");
  } catch (err) {
    toast(`Не получилось: ${err.message}`, true);
  } finally {
    $("#btn-pdf").disabled = false;
  }
}

async function loadAlerts() {
  const box = $("#alerts");
  const empty = $("#alerts-empty");
  try {
    const data = await api("/api/alerts");
    const items = data.alerts || [];
    box.innerHTML = items
      .map(
        (a) => `<article class="alert-card ${escapeHtml(a.status)}">
          <div class="alert-head">
            <span class="badge ${escapeHtml(a.status)}">${a.status === "firing" ? "сработал" : "восстановился"}</span>
            <h3>${escapeHtml(a.name)}</h3>
            <time>${escapeHtml(a.updated || a.since || "")}</time>
          </div>
          <p>${escapeHtml(a.summary || "")}</p>
        </article>`
      )
      .join("");
    empty.classList.toggle("hidden", items.length > 0);
  } catch (err) {
    toast(`Алерты недоступны: ${err.message}`, true);
  }
}

/* ---------- инициализация ---------- */

function switchView(view) {
  document.querySelectorAll(".tab").forEach((tab) => tab.classList.toggle("active", tab.dataset.view === view));
  document.querySelectorAll(".view").forEach((v) => v.classList.toggle("active", v.id === `view-${view}`));
  if (view === "menu") loadMenu();
  if (view === "alerts") loadAlerts();
}

function bind() {
  document.querySelectorAll(".tab").forEach((tab) => {
    tab.onclick = () => switchView(tab.dataset.view);
  });
  $("#search").oninput = (e) => {
    state.search = e.target.value;
    renderRecipes();
  };
  $("#btn-new-recipe").onclick = () => openEditor(null);
  $("#btn-close").onclick = closeEditor;
  $("#btn-cancel").onclick = closeEditor;
  $("#recipe-form").onsubmit = submitRecipe;
  // Закрытие окна: клик по фону и Esc.
  $("#modal").addEventListener("mousedown", (e) => {
    if (e.target.id === "modal") closeEditor();
  });
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && !$("#modal").classList.contains("hidden")) closeEditor();
  });
  $("#btn-delete").onclick = deleteRecipe;
  $("#btn-add-ingredient").onclick = () => $("#ingredients").appendChild(ingredientRow());
  $("#week").value = state.week;
  $("#week").onchange = (e) => {
    state.week = e.target.value || isoWeek(new Date());
    loadMenu();
  };
  $("#btn-save-menu").onclick = saveMenu;
  $("#btn-pdf").onclick = makePdf;
  $("#btn-refresh-alerts").onclick = loadAlerts;
  $("#modal").addEventListener("click", (e) => {
    if (e.target.id === "modal") closeEditor();
  });
}

async function init() {
  bind();
  try {
    await loadRecipes();
  } catch (err) {
    toast(`API недоступно: ${err.message}`, true);
  }
}

init();
