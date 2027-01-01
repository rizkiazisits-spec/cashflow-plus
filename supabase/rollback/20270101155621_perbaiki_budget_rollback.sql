-- Mengembalikan fungsi dan pemicu budget ke kondisi sebelum perbaiki_budget,
-- termasuk kesalahan hitung yang lama. Angka spent TIDAK dikembalikan ke nilai
-- lama: nilai itu sudah ditimpa hasil hitung ulang dan dibiarkan apa adanya.

begin;

drop trigger set_budget_spent on public.budgets;
drop function public.set_budget_spent();

CREATE OR REPLACE FUNCTION public.update_budget_spent()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
  month_str TEXT;
  delta BIGINT;
BEGIN
  month_str := TO_CHAR(NEW.date, 'YYYY-MM');
  
  IF TG_OP = 'INSERT' THEN
    delta := NEW.amount;
  ELSIF TG_OP = 'DELETE' THEN
    delta := -OLD.amount;
  ELSIF TG_OP = 'UPDATE' THEN
    delta := NEW.amount - OLD.amount;
  END IF;

  -- Update spent di tabel budgets
  UPDATE budgets
  SET spent = spent + delta,
      updated_at = NOW()
  WHERE user_id = NEW.user_id
    AND category = NEW.category
    AND month = month_str;

  RETURN NEW;
END;
$function$;

commit;
