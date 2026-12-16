"use client";

import { useEffect } from "react";
import { readAccessTokenClaims } from "@/lib/auth/claims";
import {
  rememberOfflineIdentity,
  type OfflineAllowedRole,
} from "@/lib/offline/identity";
import { createClient } from "@/lib/supabase/client";

export function RememberOfflineIdentity({
  allowedRole,
}: {
  allowedRole: OfflineAllowedRole;
}) {
  useEffect(() => {
    const supabase = createClient();
    void supabase.auth.getSession().then(({ data }) => {
      const session = data.session;
      if (!session) return;
      const claims = readAccessTokenClaims(session.access_token);
      if (!claims.tenantId || !claims.app_roles.includes(allowedRole)) return;
      rememberOfflineIdentity({
        tenantId: claims.tenantId,
        userId: session.user.id,
        role: allowedRole,
      });
    });
  }, [allowedRole]);

  return null;
}
