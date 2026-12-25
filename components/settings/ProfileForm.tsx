"use client";

import { useEffect, useRef, useState, type ChangeEvent, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { FormField } from "@/components/shared/FormField";
import {
  alertError,
  buttonPrimary,
  buttonSecondary,
  fieldControl,
  surfaceCard,
} from "@/lib/ui/styles";
import {
  removeProfilePhoto,
  updateProfile,
  uploadProfilePhoto,
} from "@/app/settings/actions";

const PHOTO_TYPES = ["image/jpeg", "image/png", "image/webp"];
const PHOTO_LIMIT = 2 * 1024 * 1024;

function initialsOf(name: string): string {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  return ((parts[0]?.[0] ?? "") + (parts.length > 1 ? parts[parts.length - 1][0] : "")).toUpperCase() || "?";
}

export function ProfileForm({
  fullName,
  email,
  loginHandle,
  isHandleOnly,
  phone,
  photoUrl,
}: {
  fullName: string;
  email: string;
  loginHandle: string | null;
  isHandleOnly: boolean;
  phone: string;
  /** A short-lived signed link to the current photo, or null when there is none. */
  photoUrl: string | null;
}) {
  const router = useRouter();
  const [name, setName] = useState(fullName);
  const [address, setAddress] = useState(email);
  const [phoneNumber, setPhoneNumber] = useState(phone);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [ready, setReady] = useState(false);

  const [photo, setPhoto] = useState<string | null>(photoUrl);
  const [photoError, setPhotoError] = useState<string | null>(null);
  const [photoNotice, setPhotoNotice] = useState<string | null>(null);
  const [photoPending, setPhotoPending] = useState(false);
  const fileInput = useRef<HTMLInputElement>(null);

  useEffect(() => {
    setReady(true);
  }, []);

  async function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);
    setNotice(null);
    setPending(true);
    const result = await updateProfile(
      isHandleOnly
        ? { fullName: name, phone: phoneNumber }
        : { fullName: name, email: address, phone: phoneNumber },
    );
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setNotice(result.notice);
    router.refresh();
  }

  async function onPhotoChosen(event: ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0];
    event.target.value = "";
    if (!file) return;
    setPhotoError(null);
    setPhotoNotice(null);
    if (!PHOTO_TYPES.includes(file.type)) {
      setPhotoError("Use a JPEG, PNG or WebP photo.");
      return;
    }
    if (file.size > PHOTO_LIMIT) {
      setPhotoError("That photo is larger than 2 MB.");
      return;
    }
    setPhotoPending(true);
    const form = new FormData();
    form.set("photo", file);
    const result = await uploadProfilePhoto(form);
    setPhotoPending(false);
    if (!result.ok) {
      setPhotoError(result.error);
      return;
    }
    setPhoto(URL.createObjectURL(file)); // show it now; the saved copy loads on the next visit
    setPhotoNotice(result.notice);
    router.refresh();
  }

  async function onPhotoRemove() {
    setPhotoError(null);
    setPhotoNotice(null);
    setPhotoPending(true);
    const result = await removeProfilePhoto();
    setPhotoPending(false);
    if (!result.ok) {
      setPhotoError(result.error);
      return;
    }
    setPhoto(null);
    setPhotoNotice(result.notice);
    router.refresh();
  }

  return (
    <div className="space-y-6">
      <section className={`${surfaceCard} p-5`} aria-labelledby="photo-heading">
        <h2 id="photo-heading" className="text-sm font-medium text-ink">
          Profile photo
        </h2>
        <div className="mt-3 flex items-center gap-4">
          {photo ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img
              src={photo}
              alt="Your profile photo"
              className="h-20 w-20 rounded-full border border-line object-cover"
            />
          ) : (
            <span
              aria-hidden
              className="flex h-20 w-20 items-center justify-center rounded-full border border-line bg-canvas text-xl font-semibold text-ink-secondary"
            >
              {initialsOf(name)}
            </span>
          )}
          <div className="flex flex-wrap gap-2">
            <input
              ref={fileInput}
              type="file"
              accept={PHOTO_TYPES.join(",")}
              onChange={onPhotoChosen}
              className="sr-only"
              id="photo-file"
              aria-label="Choose a profile photo"
            />
            <button
              type="button"
              className={buttonSecondary}
              disabled={photoPending || !ready}
              onClick={() => fileInput.current?.click()}
            >
              {photoPending ? "Saving..." : photo ? "Change photo" : "Add photo"}
            </button>
            {photo ? (
              <button
                type="button"
                className={buttonSecondary}
                disabled={photoPending || !ready}
                onClick={onPhotoRemove}
              >
                Remove
              </button>
            ) : null}
          </div>
        </div>
        <p className="mt-2 text-xs text-ink-muted">JPEG, PNG or WebP, up to 2 MB. Your school can see it.</p>
        {photoError ? (
          <p role="alert" className={`${alertError} mt-3`}>
            {photoError}
          </p>
        ) : null}
        {photoNotice ? (
          <p role="status" className="mt-3 text-sm text-ink-secondary">
            {photoNotice}
          </p>
        ) : null}
      </section>

      <form onSubmit={onSubmit} className={`${surfaceCard} space-y-5 p-5`}>
        <FormField id="full-name" label="Display name">
          <input
            id="full-name"
            name="fullName"
            value={name}
            onChange={(event) => setName(event.target.value)}
            className={fieldControl}
            autoComplete="name"
            required
          />
        </FormField>
        <FormField id="phone" label="Phone" helperText="Optional. Your school can see it.">
          <input
            id="phone"
            name="phone"
            type="tel"
            value={phoneNumber}
            onChange={(event) => setPhoneNumber(event.target.value)}
            className={fieldControl}
            autoComplete="tel"
            inputMode="tel"
            maxLength={30}
          />
        </FormField>
        {isHandleOnly ? (
          <div>
            <p className="text-sm font-medium text-ink">Login ID</p>
            <p className="mt-1 font-mono text-sm font-semibold tracking-wide text-ink">
              {loginHandle || "—"}
            </p>
            <p className="mt-1 text-xs text-ink-muted">
              This is the ID you use to sign in. It cannot be changed here.
            </p>
          </div>
        ) : (
          <FormField
            id="email"
            label="Login email"
            helperText="This is the address you use to sign in. A change is confirmed by email before it applies."
          >
            <input
              id="email"
              name="email"
              type="email"
              value={address}
              onChange={(event) => setAddress(event.target.value)}
              className={fieldControl}
              autoComplete="email"
              required
            />
          </FormField>
        )}
        {error ? (
          <p role="alert" className={alertError}>
            {error}
          </p>
        ) : null}
        {notice ? (
          <p role="status" className="text-sm text-ink-secondary">
            {notice}
          </p>
        ) : null}
        <button type="submit" disabled={pending || !ready} className={buttonPrimary}>
          {pending ? "Saving..." : "Save"}
        </button>
      </form>
    </div>
  );
}