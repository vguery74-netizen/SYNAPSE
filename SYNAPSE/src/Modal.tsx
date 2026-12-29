import { useEffect, useRef } from "react";

export function Modal({ title, close, children, wide = false, size }: { title: string; close: () => void; children: React.ReactNode; wide?: boolean; size?: "large" }) {
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => { const back = document.activeElement as HTMLElement | null; box.current?.querySelector<HTMLElement>("input,textarea,select,button")?.focus({ preventScroll: true }); return () => back?.focus?.({ preventScroll: true }); }, []);
  return (
    <div className="absolute inset-0 z-40 grid place-items-center bg-[#05070d]/45 p-6" onPointerDown={(e) => { if (e.target === e.currentTarget) close(); }}>
      <div ref={box} role="dialog" aria-modal="true" aria-label={title} className={`glass rise max-h-full w-full ${size === "large" ? "max-w-[760px]" : wide ? "max-w-[640px]" : "max-w-[420px]"} overflow-y-auto rounded-[28px] p-6`}
        onKeyDown={(e) => { if (e.key !== "Tab") return; const f = [...box.current!.querySelectorAll<HTMLElement>("input,textarea,select,button")].filter((x) => !x.matches(":disabled")), i = f.indexOf(document.activeElement as HTMLElement); if (e.shiftKey ? i <= 0 : i === f.length - 1) { e.preventDefault(); f[e.shiftKey ? f.length - 1 : 0].focus(); } }}>
        <h2 className="mb-5 text-[21px] font-medium">{title}</h2>{children}
      </div>
    </div>
  );
}
