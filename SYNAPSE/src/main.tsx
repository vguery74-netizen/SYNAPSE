import { createRoot } from "react-dom/client";
import "@fontsource-variable/outfit";
import "./styles.css";
import { App } from "./App";
import { isMac, loadConfig } from "./backend";
import { trace, trial } from "./backend";
import { Brain } from "./brain";

// Pendant un essai automatique seulement : des repères et les erreurs de la page, écrits dans le journal.
void trace(() => ({ step: "page", at: Math.round(performance.now()), hidden: document.hidden, size: [innerWidth, innerHeight] }));
addEventListener("error", (e) => void trace(() => ({ step: "erreur", message: e.message, where: `${e.filename}:${e.lineno}` })));
addEventListener("unhandledrejection", (e) => void trace(() => ({ step: "rejet", message: String(e.reason) })));
for (const s of [3, 20, 60]) setTimeout(() => void trace(() => ({ step: `${s} s`, at: Math.round(performance.now()), hidden: document.hidden, elements: document.querySelectorAll("*").length })), s * 1000);


document.documentElement.classList.toggle("mac", isMac);
trial().then((t) => { Brain.trial = t; return loadConfig(); }).then(({ config, notice }) => createRoot(document.getElementById("root")!).render(<App initial={config} notice={notice} />));
