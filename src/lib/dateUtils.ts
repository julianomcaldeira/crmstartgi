import { format } from "date-fns";
import { ptBR } from "date-fns/locale";

/** Shown instead of crashing the screen when a stored date cannot be read (e.g. a mistyped year). */
export const INVALID_DATE_LABEL = "Data inválida";

/**
 * Parses a date-only string (YYYY-MM-DD) correctly without timezone issues.
 * Adding T12:00:00 prevents the date from shifting due to timezone offset.
 * 
 * @param dateString - Date string in YYYY-MM-DD format
 * @returns Date object at noon local time
 */
export const parseDateOnly = (dateString: string): Date => {
  return new Date(dateString + 'T12:00:00');
};

/**
 * Formats a date-only string to Brazilian locale format (dd/MM/yyyy)
 * 
 * @param dateString - Date string in YYYY-MM-DD format
 * @param formatPattern - Optional format pattern (default: "dd/MM/yyyy")
 * @returns Formatted date string
 */
export const formatDateBR = (dateString: string, formatPattern: string = "dd/MM/yyyy"): string => {
  const date = parseDateOnly(dateString);
  if (isNaN(date.getTime())) return INVALID_DATE_LABEL;
  return format(date, formatPattern, { locale: ptBR });
};

/**
 * Formats a date-only string to short Brazilian locale format (dd/MM/yy)
 * 
 * @param dateString - Date string in YYYY-MM-DD format
 * @returns Formatted date string
 */
export const formatDateShortBR = (dateString: string): string => {
  const date = parseDateOnly(dateString);
  if (isNaN(date.getTime())) return INVALID_DATE_LABEL;
  return format(date, "dd/MM/yy", { locale: ptBR });
};

/**
 * Formats a date-only string to locale string using toLocaleDateString
 * 
 * @param dateString - Date string in YYYY-MM-DD format
 * @returns Formatted date string in pt-BR locale
 */
export const formatDateLocaleBR = (dateString: string): string => {
  const date = parseDateOnly(dateString);
  if (isNaN(date.getTime())) return INVALID_DATE_LABEL;
  return date.toLocaleDateString('pt-BR');
};
