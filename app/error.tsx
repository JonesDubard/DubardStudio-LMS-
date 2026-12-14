"use client";

import { useEffect } from "react";
import { buttonPrimary } from "@/lib/ui/styles";

export default function AppError({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  useEffect(() => {
    console.error("app_error_boundary", error);
  }, [error]);

  return (
    <main className="mx-auto flex min-h-dvh max-w-md flex-col justify-center gap-4 px-4 py-10 text-ink">
      <h1 className="text-xl font-semibold">Something went wrong</h1>
      <p className="text-sm text-ink-secondary">
        The page hit an unexpected error. You can try again, or go back to sign
        in.
      </p>
      <button type="button" className={`${buttonPrimary} min-h-12 w-full`} onClick={reset}>
        Try again
      </button>
      <a href="/login" className="text-center text-sm underline">
        Back to sign in
      </a>
    </main>
  );
}
