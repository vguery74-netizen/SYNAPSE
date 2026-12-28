import { createRoot } from "react-dom/client";
import "@fontsource-variable/outfit";
import "./styles.css";
import { App } from "./App";
import { isMac, loadConfig } from "./backend";

document.documentElement.classList.toggle("mac", isMac);
loadConfig().then(({ config, notice }) => createRoot(document.getElementById("root")!).render(<App initial={config} notice={notice} />));
