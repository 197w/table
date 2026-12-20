-- Pomocnicze funkcje czasu pracy z 0123 ze stałą ścieżką wyszukiwania (ostrzeżenie Supabase
-- „function_search_path_mutable”, 20.12.2026). Obie używają tylko `now()` z pg_catalog i pełnych nazw.
alter function private.dev_session_grace() set search_path = '';
alter function private.dev_session_end_at(timestamptz, timestamptz) set search_path = '';
