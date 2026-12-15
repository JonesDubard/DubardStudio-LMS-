export type AdminOnboardingData = {
  currentYearName: string | null;
  currentTermName: string | null;
  classCount: number;
  subjectCount: number;
  courseCount: number;
  teacherAssignmentCount: number;
  activeStudentCount: number;
};

export type AdminOnboardingItem = {
  id: string;
  title: string;
  description: string;
  href: string;
  complete: boolean;
};

export function buildAdminOnboardingChecklist(data: AdminOnboardingData): {
  items: AdminOnboardingItem[];
  completedCount: number;
  totalCount: number;
  nextStep: AdminOnboardingItem | null;
} {
  const items: AdminOnboardingItem[] = [
    {
      id: "year",
      title: "Year",
      description: data.currentYearName
        ? `${data.currentYearName} is the current academic year.`
        : "Set a current academic year.",
      href: "/admin/academic/years",
      complete: data.currentYearName !== null,
    },
    {
      id: "term",
      title: "Term",
      description: data.currentTermName
        ? `${data.currentTermName} is the current term.`
        : "Set a current term in the current year.",
      href: "/admin/academic/terms",
      complete: data.currentTermName !== null,
    },
    {
      id: "class",
      title: "Class",
      description: `${data.classCount} ${data.classCount === 1 ? "class" : "classes"} added.`,
      href: "/admin/academic/classes",
      complete: data.classCount > 0,
    },
    {
      id: "subject",
      title: "Subject",
      description: `${data.subjectCount} ${data.subjectCount === 1 ? "subject" : "subjects"} added.`,
      href: "/admin/academic/subjects",
      complete: data.subjectCount > 0,
    },
    {
      id: "course",
      title: "Course",
      description: `${data.courseCount} ${data.courseCount === 1 ? "course" : "courses"} in the current term.`,
      href: "/admin/academic/courses",
      complete: data.courseCount > 0,
    },
    {
      id: "teacher",
      title: "Teacher",
      description: `${data.teacherAssignmentCount} ${data.teacherAssignmentCount === 1 ? "class assignment" : "class assignments"} made.`,
      href: "/admin/people/teachers",
      complete: data.teacherAssignmentCount > 0,
    },
    {
      id: "student",
      title: "Student",
      description: `${data.activeStudentCount} ${data.activeStudentCount === 1 ? "student enrolled" : "students enrolled"} in the current year.`,
      href: "/admin/people/students",
      complete: data.activeStudentCount > 0,
    },
  ];
  const completedCount = items.filter((item) => item.complete).length;

  return {
    items,
    completedCount,
    totalCount: items.length,
    nextStep: items.find((item) => !item.complete) ?? null,
  };
}
