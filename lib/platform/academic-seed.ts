import type { SupabaseClient } from "@supabase/supabase-js";
import { ensureCourseForTerm } from "@/lib/academic/courses";

export type SeedAcademicYear = {
  id: string;
  name: string;
  start_date: string;
  end_date: string;
  is_current: boolean;
};

export type SeedAcademicTerm = {
  id: string;
  tenant_id: string;
  academic_year_id: string;
  name: string;
  start_date: string;
  end_date: string;
  sequence: number;
  is_current: boolean;
};

type NamedSeedRow = { id: string; name: string };
type ClassSubjectSeedRow = { id: string };

export type DefaultAcademicSeedStore = {
  listYears(tenantId: string): Promise<SeedAcademicYear[]>;
  createYear(input: {
    tenant_id: string;
    name: string;
    start_date: string;
    end_date: string;
  }): Promise<SeedAcademicYear>;
  markYearCurrent(tenantId: string, yearId: string): Promise<void>;
  listTerms(tenantId: string): Promise<SeedAcademicTerm[]>;
  createTerm(input: {
    tenant_id: string;
    academic_year_id: string;
    name: string;
    start_date: string;
    end_date: string;
    sequence: number;
  }): Promise<SeedAcademicTerm>;
  markTermCurrent(tenantId: string, termId: string): Promise<void>;
  findClass(tenantId: string, name: string): Promise<NamedSeedRow | null>;
  createClass(tenantId: string, name: string): Promise<NamedSeedRow>;
  findSubject(tenantId: string, name: string): Promise<NamedSeedRow | null>;
  createSubject(tenantId: string, name: string): Promise<NamedSeedRow>;
  findClassSubject(
    tenantId: string,
    classId: string,
    subjectId: string,
  ): Promise<ClassSubjectSeedRow | null>;
  createClassSubject(
    tenantId: string,
    classId: string,
    subjectId: string,
  ): Promise<ClassSubjectSeedRow>;
  ensureCourse(input: {
    tenantId: string;
    classSubjectId: string;
    termId: string;
    className: string;
    subjectName: string;
    termName: string;
  }): Promise<string>;
};

function dbFailure(context: string, message: string): Error {
  return new Error(`${context}: ${message}`);
}

function defaultYearDates(now: Date): {
  name: string;
  start_date: string;
  end_date: string;
} {
  const year = now.getUTCFullYear();
  const startYear = now.getUTCMonth() >= 6 ? year : year - 1;
  return {
    name: `${startYear}-${startYear + 1}`,
    start_date: `${startYear}-09-01`,
    end_date: `${startYear + 1}-08-31`,
  };
}

function chooseCurrentYear(
  years: SeedAcademicYear[],
): SeedAcademicYear | null {
  return (
    years.find((year) => year.is_current) ??
    [...years].sort((a, b) => b.start_date.localeCompare(a.start_date))[0] ??
    null
  );
}

function chooseTerm(
  terms: SeedAcademicTerm[],
  yearId: string,
): SeedAcademicTerm | null {
  return (
    terms.find((term) => term.is_current) ??
    terms
      .filter((term) => term.academic_year_id === yearId)
      .sort((a, b) => a.sequence - b.sequence)[0] ??
    null
  );
}

export async function seedDefaultAcademicShape(
  store: DefaultAcademicSeedStore,
  tenantId: string,
  now = new Date(),
): Promise<{
  academicYearId: string;
  termId: string;
  classId: string;
  subjectId: string;
  classSubjectId: string;
  courseId: string;
}> {
  const years = await store.listYears(tenantId);
  let year = chooseCurrentYear(years);

  if (!year) {
    const defaults = defaultYearDates(now);
    year = await store.createYear({ tenant_id: tenantId, ...defaults });
  }
  if (!year.is_current) {
    await store.markYearCurrent(tenantId, year.id);
    year = { ...year, is_current: true };
  }

  const terms = await store.listTerms(tenantId);
  let term = chooseTerm(terms, year.id);
  if (term && term.academic_year_id !== year.id) {
    const termYear = years.find((row) => row.id === term?.academic_year_id);
    if (!termYear) {
      throw dbFailure("terms", "the current term's academic year was not found");
    }
    if (!termYear.is_current) {
      await store.markYearCurrent(tenantId, termYear.id);
      year = { ...termYear, is_current: true };
    } else {
      year = termYear;
    }
  }

  if (!term) {
    const yearTerms = terms.filter(
      (row) => row.academic_year_id === year?.id,
    );
    term = await store.createTerm({
      tenant_id: tenantId,
      academic_year_id: year.id,
      name: "Term 1",
      start_date: year.start_date,
      end_date: year.end_date,
      sequence: Math.max(0, ...yearTerms.map((row) => row.sequence)) + 1,
    });
  }
  if (!term.is_current) {
    await store.markTermCurrent(tenantId, term.id);
    term = { ...term, is_current: true };
  }

  const existingClass = await store.findClass(tenantId, "Class 1");
  const schoolClass =
    existingClass ?? (await store.createClass(tenantId, "Class 1"));
  const existingSubject = await store.findSubject(tenantId, "General");
  const subject =
    existingSubject ?? (await store.createSubject(tenantId, "General"));
  const existingLink = await store.findClassSubject(
    tenantId,
    schoolClass.id,
    subject.id,
  );
  const classSubject =
    existingLink ??
    (await store.createClassSubject(tenantId, schoolClass.id, subject.id));
  const courseId = await store.ensureCourse({
    tenantId,
    classSubjectId: classSubject.id,
    termId: term.id,
    className: schoolClass.name,
    subjectName: subject.name,
    termName: term.name,
  });

  return {
    academicYearId: year.id,
    termId: term.id,
    classId: schoolClass.id,
    subjectId: subject.id,
    classSubjectId: classSubject.id,
    courseId,
  };
}

export function createDefaultAcademicSeedStore(
  supabase: SupabaseClient,
): DefaultAcademicSeedStore {
  return {
    async listYears(tenantId) {
      const { data, error } = await supabase
        .from("academic_years")
        .select("id, name, start_date, end_date, is_current")
        .eq("tenant_id", tenantId);
      if (error) throw dbFailure("academic_years", error.message);
      return (data ?? []) as SeedAcademicYear[];
    },
    async createYear(input) {
      const { data, error } = await supabase
        .from("academic_years")
        .insert({ ...input, is_current: false })
        .select("id, name, start_date, end_date, is_current")
        .single();
      if (error) throw dbFailure("academic_years", error.message);
      if (!data) throw dbFailure("academic_years", "the default year was not created");
      return data as SeedAcademicYear;
    },
    async markYearCurrent(tenantId, yearId) {
      const cleared = await supabase
        .from("academic_years")
        .update({ is_current: false })
        .eq("tenant_id", tenantId)
        .eq("is_current", true);
      if (cleared.error) throw dbFailure("academic_years", cleared.error.message);
      const marked = await supabase
        .from("academic_years")
        .update({ is_current: true })
        .eq("tenant_id", tenantId)
        .eq("id", yearId)
        .select("id")
        .maybeSingle();
      if (marked.error) throw dbFailure("academic_years", marked.error.message);
      if (!marked.data) throw dbFailure("academic_years", "the current year was not updated");
    },
    async listTerms(tenantId) {
      const { data, error } = await supabase
        .from("terms")
        .select("id, tenant_id, academic_year_id, name, start_date, end_date, sequence, is_current")
        .eq("tenant_id", tenantId)
        .order("sequence", { ascending: true });
      if (error) throw dbFailure("terms", error.message);
      return (data ?? []) as SeedAcademicTerm[];
    },
    async createTerm(input) {
      const { data, error } = await supabase
        .from("terms")
        .insert({ ...input, is_current: false })
        .select("id, tenant_id, academic_year_id, name, start_date, end_date, sequence, is_current")
        .single();
      if (error) throw dbFailure("terms", error.message);
      if (!data) throw dbFailure("terms", "the default term was not created");
      return data as SeedAcademicTerm;
    },
    async markTermCurrent(tenantId, termId) {
      const cleared = await supabase
        .from("terms")
        .update({ is_current: false })
        .eq("tenant_id", tenantId)
        .eq("is_current", true);
      if (cleared.error) throw dbFailure("terms", cleared.error.message);
      const marked = await supabase
        .from("terms")
        .update({ is_current: true })
        .eq("tenant_id", tenantId)
        .eq("id", termId)
        .select("id")
        .maybeSingle();
      if (marked.error) throw dbFailure("terms", marked.error.message);
      if (!marked.data) throw dbFailure("terms", "the current term was not updated");
    },
    async findClass(tenantId, name) {
      const { data, error } = await supabase
        .from("classes")
        .select("id, name")
        .eq("tenant_id", tenantId)
        .eq("name", name)
        .maybeSingle();
      if (error) throw dbFailure("classes", error.message);
      return data as NamedSeedRow | null;
    },
    async createClass(tenantId, name) {
      const { data, error } = await supabase
        .from("classes")
        .insert({ tenant_id: tenantId, name })
        .select("id, name")
        .single();
      if (error) throw dbFailure("classes", error.message);
      if (!data) throw dbFailure("classes", "the default class was not created");
      return data as NamedSeedRow;
    },
    async findSubject(tenantId, name) {
      const { data, error } = await supabase
        .from("subjects")
        .select("id, name")
        .eq("tenant_id", tenantId)
        .eq("name", name)
        .maybeSingle();
      if (error) throw dbFailure("subjects", error.message);
      return data as NamedSeedRow | null;
    },
    async createSubject(tenantId, name) {
      const { data, error } = await supabase
        .from("subjects")
        .insert({ tenant_id: tenantId, name })
        .select("id, name")
        .single();
      if (error) throw dbFailure("subjects", error.message);
      if (!data) throw dbFailure("subjects", "the default subject was not created");
      return data as NamedSeedRow;
    },
    async findClassSubject(tenantId, classId, subjectId) {
      const { data, error } = await supabase
        .from("class_subjects")
        .select("id")
        .eq("tenant_id", tenantId)
        .eq("class_id", classId)
        .eq("subject_id", subjectId)
        .maybeSingle();
      if (error) throw dbFailure("class_subjects", error.message);
      return data as ClassSubjectSeedRow | null;
    },
    async createClassSubject(tenantId, classId, subjectId) {
      const { data, error } = await supabase
        .from("class_subjects")
        .insert({
          tenant_id: tenantId,
          class_id: classId,
          subject_id: subjectId,
        })
        .select("id")
        .single();
      if (error) throw dbFailure("class_subjects", error.message);
      if (!data) throw dbFailure("class_subjects", "the default class link was not created");
      return data as ClassSubjectSeedRow;
    },
    ensureCourse(input) {
      return ensureCourseForTerm(supabase, input);
    },
  };
}
