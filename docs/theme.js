(() => {
  const storageKey = "docklauncher-theme";
  const validPreferences = ["system", "light", "dark"];
  const colorScheme = window.matchMedia("(prefers-color-scheme: dark)");
  let preference = "system";

  try {
    const savedPreference = localStorage.getItem(storageKey);
    if (validPreferences.includes(savedPreference)) preference = savedPreference;
  } catch (error) {
    console.warn("Could not read the saved theme preference.", error);
  }

  function applyTheme() {
    const theme = preference === "system" ? (colorScheme.matches ? "dark" : "light") : preference;
    document.documentElement.dataset.theme = theme;
    const themeColor = document.querySelector('meta[name="theme-color"]');
    if (themeColor) themeColor.content = theme === "dark" ? "#10131e" : "#f6f6fb";
  }

  function updateTheme() {
    if (preference === "system") applyTheme();
  }

  applyTheme();
  if (typeof colorScheme.addEventListener === "function") {
    colorScheme.addEventListener("change", updateTheme);
  } else {
    colorScheme.addListener(updateTheme);
  }

  document.addEventListener("DOMContentLoaded", () => {
    const picker = document.querySelector(".preferences-picker");
    const toggle = document.querySelector("#preferences-toggle");
    const menu = document.querySelector("#preferences-menu");
    const options = [...menu.querySelectorAll(".theme-option")];

    function syncOptions() {
      options.forEach((option) => {
        const selected = option.dataset.themePreference === preference;
        option.setAttribute("aria-checked", String(selected));
      });
    }

    function closePreferencesMenu() {
      menu.hidden = true;
      toggle.setAttribute("aria-expanded", "false");
      picker.classList.remove("is-open");
      toggle.focus();
    }

    function choosePreference(value) {
      preference = value;
      applyTheme();
      syncOptions();
      try {
        localStorage.setItem(storageKey, preference);
      } catch (error) {
        console.warn("Could not save the theme preference.", error);
      }
      closePreferencesMenu();
    }

    syncOptions();

    options.forEach((option) => {
      option.addEventListener("click", () => {
        choosePreference(option.dataset.themePreference);
      });
    });
  });
})();
