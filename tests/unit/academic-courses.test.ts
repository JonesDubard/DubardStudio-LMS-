import { describe, expect, it, vi } from "vitest";
import {
  defaultCourseName,
  ensureCourseForTerm,
} from "../../lib/academic/courses";
import {
  seedDefaultAcademicShape,
  type DefaultAcademicSeedStore,
  type SeedAcademicTerm,
  type SeedAcademicYear,
} from "../../lib/platform/academic-seed";
import type { SupabaseClient } from "@supabase/supabase-js";

describe("default course creation", () => {
  it("uses readable class, subject, and term names", () => {
    expect(defaultCourseName("3rd Grade", "English", "Term 1")).toBe(
      "3rd Grade English (Term 1)",
    );
  });

  it("inserts a course with the readable name when one does not exist", async () => {
    const inserted: Record<string, unknown>[] = [];
    let existingLookups = 0;
    const query = {
      select: vi.fn(() => query),
      eq: vi.fn(() => query),
      maybeSingle: vi.fn(async () => {
        existingLookups += 1;
        return { data: null, error: null };
      }),
      insert: vi.fn((row: Record<string, unknown>) => {
        inserted.push(row);
        return query;
      }),
      single: vi.fn(async () => ({ data: { id: "course-id" }, error: null })),
    };
    const supabase = {
      from: vi.fn(() => query),
    } as unknown as SupabaseClient;

    await expect(
      ensureCourseForTerm(supabase, {
        tenantId: "tenant-id",
        classSubjectId: "class-subject-id",
        termId: "term-id",
        className: "3rd Grade",
        subjectName: "English",
        termName: "Term 1",
      }),
    ).resolves.toBe("course-id");
    expect(existingLookups).toBe(1);
    expect(inserted).toEqual([
      {
        tenant_id: "tenant-id",
        class_subject_id: "class-subject-id",
        term_id: "term-id",
        name: "3rd Grade English (Term 1)",
      },
    ]);
  });

  it("does not insert a duplicate course for the same term", async () => {
    const insert = vi.fn();
    const query = {
      select: vi.fn(() => query),
      eq: vi.fn(() => query),
      maybeSingle: vi.fn(async () => ({
        data: { id: "existing-course" },
        error: null,
      })),
      insert,
      single: vi.fn(),
    };
    const supabase = {
      from: vi.fn(() => query),
    } as unknown as SupabaseClient;

    await expect(
      ensureCourseForTerm(supabase, {
        tenantId: "tenant-id",
        classSubjectId: "class-subject-id",
        termId: "term-id",
        className: "3rd Grade",
        subjectName: "English",
        termName: "Term 1",
      }),
    ).resolves.toBe("existing-course");
    expect(insert).not.toHaveBeenCalled();
  });
});

describe("default academic shape provisioning", () => {
  it("is idempotent across repeated seeds", async () => {
    const years: SeedAcademicYear[] = [];
    const terms: SeedAcademicTerm[] = [];
    const classes: { id: string; name: string }[] = [];
    const subjects: { id: string; name: string }[] = [];
    const links: { id: string; classId: string; subjectId: string }[] = [];
    const courses = new Map<string, string>();
    let id = 0;
    const nextId = () => `id-${++id}`;

    const store: DefaultAcademicSeedStore = {
      async listYears() {
        return years;
      },
      async createYear(input) {
        const row = { ...input, id: nextId(), is_current: false };
        years.push(row);
        return row;
      },
      async markYearCurrent(_tenantId, yearId) {
        for (const year of years) year.is_current = year.id === yearId;
      },
      async listTerms() {
        return terms;
      },
      async createTerm(input) {
        const row = {
          ...input,
          id: nextId(),
          is_current: false,
        };
        terms.push(row);
        return row;
      },
      async markTermCurrent(_tenantId, termId) {
        for (const term of terms) term.is_current = term.id === termId;
      },
      async findClass(_tenantId, name) {
        return classes.find((row) => row.name === name) ?? null;
      },
      async createClass(_tenantId, name) {
        const row = { id: nextId(), name };
        classes.push(row);
        return row;
      },
      async findSubject(_tenantId, name) {
        return subjects.find((row) => row.name === name) ?? null;
      },
      async createSubject(_tenantId, name) {
        const row = { id: nextId(), name };
        subjects.push(row);
        return row;
      },
      async findClassSubject(_tenantId, classId, subjectId) {
        return links.find(
          (row) => row.classId === classId && row.subjectId === subjectId,
        ) ?? null;
      },
      async createClassSubject(_tenantId, classId, subjectId) {
        const row = { id: nextId(), classId, subjectId };
        links.push(row);
        return { id: row.id };
      },
      async ensureCourse(input) {
        const key = `${input.classSubjectId}:${input.termId}`;
        const existing = courses.get(key);
        if (existing) return existing;
        const courseId = nextId();
        courses.set(key, courseId);
        return courseId;
      },
    };

    const now = new Date("2026-12-15T12:00:00Z");
    const first = await seedDefaultAcademicShape(store, "tenant-id", now);
    const second = await seedDefaultAcademicShape(store, "tenant-id", now);

    expect(second).toEqual(first);
    expect(years).toHaveLength(1);
    expect(terms).toHaveLength(1);
    expect(classes).toHaveLength(1);
    expect(subjects).toHaveLength(1);
    expect(links).toHaveLength(1);
    expect(courses.size).toBe(1);
    expect(years[0].is_current).toBe(true);
    expect(terms[0].is_current).toBe(true);
  });
});
