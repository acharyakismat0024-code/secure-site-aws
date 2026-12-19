const form = document.getElementById("contact-form");
const statusEl = document.getElementById("status");
const button = form.querySelector("button");
const fields = ["name", "email", "message"];

function showErrors(errors) {
  for (const field of fields) {
    const input = document.getElementById(field);
    const message = errors[field] || "";
    document.getElementById(`${field}-error`).textContent = message;
    input.setAttribute("aria-invalid", message ? "true" : "false");
  }
}

function setStatus(text, kind) {
  statusEl.textContent = text;
  statusEl.className = kind;
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  showErrors({});
  setStatus("", "");
  button.disabled = true;

  const data = Object.fromEntries(new FormData(form));

  try {
    // Same origin as the page: CloudFront sends /api/* to API Gateway.
    const response = await fetch("/api/contact", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(data),
    });
    const result = await response.json().catch(() => ({}));

    if (response.ok) {
      form.reset();
      setStatus("Thanks, your message was sent.", "ok");
    } else if (response.status === 400 && result.fields) {
      showErrors(result.fields);
      setStatus("Please fix the fields above.", "fail");
    } else {
      setStatus("Sorry, something went wrong. Please try again.", "fail");
    }
  } catch {
    setStatus("Couldn't reach the server. Check your connection and try again.", "fail");
  } finally {
    button.disabled = false;
  }
});
