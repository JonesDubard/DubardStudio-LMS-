import { describe, expect, it } from "vitest";
import { parseAuditFilters } from "../../lib/platform/audit";

describe("parseAuditFilters", () => {
  it("accepts date, tenant, and action filters", () => {
    expect(
      parseAuditFilters({
        from: "2026-12-01",
        to: "2026-12-16",
        tenant: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1",
        action: "tenant.create",
      }),
    ).toEqual({
      from: "2026-12-01T00:00:00.000Z",
      to: "2026-12-17T00:00:00.000Z",
      tenantId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1",
      action: "tenant.create",
      cursor: null,
    });
  });

  it("drops invalid filters", () => {
    expect(
      parseAuditFilters({
        from: "not-a-date",
        tenant: "nope",
        action: "TENANT CREATE",
      }),
    ).toEqual({
      from: null,
      to: null,
      tenantId: null,
      action: null,
      cursor: null,
    });
  });
});
