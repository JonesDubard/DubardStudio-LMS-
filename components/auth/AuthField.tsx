"use client";

import { useEffect, useState, type ReactNode } from "react";
import { alertError, buttonPrimary, fieldControl, fieldLabel } from "@/lib/ui/styles";

export function AuthField({
  id,
  label,
  type,
  autoComplete,
  value,
  onChange,
  className,
  required = true,
}: {
  id: string;
  label: string;
  type?: "email" | "password" | "text" | "tel";
  autoComplete?: string;
  value: string;
  onChange: (value: string) => void;
  className?: string;
  required?: boolean;
}) {
  const [visible, setVisible] = useState(false);
  const resolvedType = type ?? "text";
  const inputType = resolvedType === "password" && visible ? "text" : resolvedType;

  return (
    <div>
      <label htmlFor={id} className={fieldLabel}>
        {label}
      </label>
      <div className="relative">
        <input
          id={id}
          name={id}
          type={inputType}
          autoComplete={autoComplete}
          required={required}
          value={value}
          onChange={(event) => onChange(event.target.value)}
          className={
            resolvedType === "password"
              ? `${fieldControl} ${className ?? ""} pr-16`
              : `${fieldControl} ${className ?? ""}`
          }
        />
        {resolvedType === "password" ? (
          <button
            type="button"
            className="absolute inset-y-1 right-1 rounded-md px-2 text-xs font-semibold text-ink-secondary transition-colors duration-200 hover:text-ink focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand-ring"
            aria-pressed={visible}
            onClick={() => setVisible((current) => !current)}
          >
            {visible ? "Hide" : "Show"}
          </button>
        ) : null}
      </div>
    </div>
  );
}

export function AuthError({ children }: { children: ReactNode }) {
  return (
    <p role="alert" className={alertError}>
      {children}
    </p>
  );
}

export function AuthSubmit({
  pending,
  label,
  pendingLabel,
}: {
  pending: boolean;
  label: string;
  pendingLabel: string;
}) {
  const [ready, setReady] = useState(false);
  useEffect(() => {
    setReady(true);
  }, []);

  return (
    <button
      type="submit"
      disabled={pending || !ready}
      className={`${buttonPrimary} min-h-12 w-full py-3`}
    >
      {pending ? pendingLabel : label}
    </button>
  );
}
