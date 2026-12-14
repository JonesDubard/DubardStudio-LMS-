"use client";

import type { MouseEvent, ReactNode } from "react";

export function StopLinkClick({ children }: { children: ReactNode }) {
  function stopClick(event: MouseEvent<HTMLDivElement>) {
    event.preventDefault();
    event.stopPropagation();
  }

  return (
    <div className="mt-2" onClick={stopClick}>
      {children}
    </div>
  );
}
