/*
 * GalaxySchool's next live class. Set it to null between terms.
 * when: an ISO time with the offset, for example "2027-01-09T21:00+08:00".
 */
export interface Class { title: string; when: string; lesson?: string }
export const nextClass: Class | null = null;
