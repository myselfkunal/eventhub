const API = "/api";

const eventsEl = document.getElementById("events");
const statusEl = document.getElementById("status");
const dialog = document.getElementById("register-dialog");
const form = document.getElementById("register-form");
const formMessage = document.getElementById("form-message");
let currentEventId = null;

async function loadEvents() {
  try {
    const res = await fetch(`${API}/events`);
    if (!res.ok) throw new Error(`API returned ${res.status}`);
    const events = await res.json();
    statusEl.textContent = "";
    eventsEl.innerHTML = "";
    events.forEach(renderEvent);
  } catch (err) {
    statusEl.textContent = `Could not load events: ${err.message}`;
  }
}

function renderEvent(event) {
  const card = document.createElement("article");
  card.className = "card";
  const date = new Date(event.starts_at).toLocaleString("en-IN", {
    dateStyle: "medium",
    timeStyle: "short",
  });
  const full = event.registered >= event.capacity;
  card.innerHTML = `
    <h2></h2>
    <div class="meta"></div>
    <p></p>
    <div class="seats">${event.registered} / ${event.capacity} registered</div>
    <button ${full ? "disabled" : ""}>${full ? "Full" : "Register"}</button>
  `;
  card.querySelector("h2").textContent = event.title;
  card.querySelector(".meta").textContent = `${date} · ${event.venue}`;
  card.querySelector("p").textContent = event.description;
  card.querySelector("button").addEventListener("click", () => openDialog(event));
  eventsEl.appendChild(card);
}

function openDialog(event) {
  currentEventId = event.id;
  document.getElementById("dialog-title").textContent = `Register: ${event.title}`;
  formMessage.textContent = "";
  form.reset();
  dialog.showModal();
}

document.getElementById("cancel").addEventListener("click", () => dialog.close());

form.addEventListener("submit", async (e) => {
  e.preventDefault();
  const data = Object.fromEntries(new FormData(form));
  try {
    const res = await fetch(`${API}/events/${currentEventId}/register`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(data),
    });
    const body = await res.json();
    if (!res.ok) {
      formMessage.textContent = typeof body.detail === "string" ? body.detail : "Registration failed";
      return;
    }
    dialog.close();
    loadEvents();
  } catch (err) {
    formMessage.textContent = `Could not reach the API: ${err.message}`;
  }
});

loadEvents();
