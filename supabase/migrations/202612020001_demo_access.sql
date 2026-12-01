-- Preserve existing records while making public demo accounts use sample data only.
BEGIN;

CREATE SCHEMA IF NOT EXISTS cheatlock_private;
REVOKE ALL ON SCHEMA cheatlock_private FROM PUBLIC;
GRANT USAGE ON SCHEMA cheatlock_private TO authenticated;

ALTER TABLE public.users ADD COLUMN IF NOT EXISTS is_demo boolean NOT NULL DEFAULT false;
ALTER TABLE public.classes ADD COLUMN IF NOT EXISTS is_demo boolean NOT NULL DEFAULT false;
ALTER TABLE public.exams ADD COLUMN IF NOT EXISTS is_demo boolean NOT NULL DEFAULT false;

-- These tables were disabled in the restored database. Policies require RLS to be on.
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.classes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_attempts ENABLE ROW LEVEL SECURITY;

-- Role lookups must not recursively invoke the RLS policies on public.users.
CREATE OR REPLACE FUNCTION cheatlock_private.current_user_role()
RETURNS public.user_role LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$ SELECT role FROM public.users WHERE id = auth.uid() $$;

CREATE OR REPLACE FUNCTION cheatlock_private.current_user_is_demo()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$ SELECT COALESCE((SELECT is_demo FROM public.users WHERE id = auth.uid()), false) $$;

CREATE OR REPLACE FUNCTION cheatlock_private.current_user_class_id()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$ SELECT class_id FROM public.users WHERE id = auth.uid() $$;

REVOKE ALL ON FUNCTION cheatlock_private.current_user_role() FROM PUBLIC;
REVOKE ALL ON FUNCTION cheatlock_private.current_user_is_demo() FROM PUBLIC;
REVOKE ALL ON FUNCTION cheatlock_private.current_user_class_id() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION cheatlock_private.current_user_role(), cheatlock_private.current_user_is_demo(), cheatlock_private.current_user_class_id() TO authenticated;

DROP POLICY IF EXISTS "Admins can view all users" ON public.users;
CREATE POLICY "Admins can view all users" ON public.users FOR SELECT TO authenticated
USING (cheatlock_private.current_user_role() = 'admin');
DROP POLICY IF EXISTS "Admins can insert users" ON public.users;
CREATE POLICY "Admins can insert users" ON public.users FOR INSERT TO authenticated
WITH CHECK (cheatlock_private.current_user_role() = 'admin');
DROP POLICY IF EXISTS "Admins can update users" ON public.users;
CREATE POLICY "Admins can update users" ON public.users FOR UPDATE TO authenticated
USING (cheatlock_private.current_user_role() = 'admin') WITH CHECK (cheatlock_private.current_user_role() = 'admin');

DROP POLICY IF EXISTS "Admins can delete users" ON public.users;
CREATE POLICY "Admins can delete users" ON public.users FOR DELETE TO authenticated
USING (cheatlock_private.current_user_role() = 'admin');

-- Preserve teachers' report access to students in their own classes or exam attempts.
CREATE OR REPLACE FUNCTION cheatlock_private.teacher_can_read_student(student_uuid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT cheatlock_private.current_user_role() = 'teacher' AND (
    EXISTS (SELECT 1 FROM public.exams e JOIN public.exam_attempts a ON a.exam_id = e.id
      WHERE e.teacher_id = auth.uid() AND a.student_id = student_uuid)
    OR EXISTS (SELECT 1 FROM public.classes c JOIN public.users u ON u.class_id = c.id
      WHERE c.teacher_id = auth.uid() AND u.id = student_uuid)
  )
$$;
REVOKE ALL ON FUNCTION cheatlock_private.teacher_can_read_student(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION cheatlock_private.teacher_can_read_student(uuid) TO authenticated;
DROP POLICY IF EXISTS "Teachers can read their students" ON public.users;
CREATE POLICY "Teachers can read their students" ON public.users FOR SELECT TO authenticated
USING (role = 'student' AND cheatlock_private.teacher_can_read_student(id));

DROP POLICY IF EXISTS "Teachers can delete their exams" ON public.exams;
CREATE POLICY "Teachers can delete their exams" ON public.exams FOR DELETE TO authenticated
USING (teacher_id = auth.uid());

-- New signups always start as students; role metadata supplied by a client is ignored.
CREATE OR REPLACE FUNCTION cheatlock_private.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.users (id, email, full_name, role)
  VALUES (NEW.id, NEW.email, COALESCE(NULLIF(trim(NEW.raw_user_meta_data->>'full_name'), ''), 'Student'), 'student')
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION cheatlock_private.handle_new_user() FROM PUBLIC;
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users
FOR EACH ROW EXECUTE FUNCTION cheatlock_private.handle_new_user();

CREATE OR REPLACE FUNCTION cheatlock_private.demo_can_access_exam(exam_uuid uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT NOT cheatlock_private.current_user_is_demo() OR EXISTS (
    SELECT 1 FROM public.exams e WHERE e.id = exam_uuid AND e.is_demo
      AND (e.teacher_id = auth.uid() OR e.class_id = cheatlock_private.current_user_class_id())
  )
$$;
REVOKE ALL ON FUNCTION cheatlock_private.demo_can_access_exam(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION cheatlock_private.demo_can_access_exam(uuid) TO authenticated;

-- Restrictive policies supplement existing permissions instead of granting general access.
DROP POLICY IF EXISTS "Demo profile isolation" ON public.users;
CREATE POLICY "Demo profile isolation" ON public.users AS RESTRICTIVE FOR ALL TO authenticated
USING (NOT cheatlock_private.current_user_is_demo() OR (is_demo AND (id = auth.uid() OR class_id = cheatlock_private.current_user_class_id())))
WITH CHECK (NOT cheatlock_private.current_user_is_demo() OR (is_demo AND (id = auth.uid() OR class_id = cheatlock_private.current_user_class_id())));

DROP POLICY IF EXISTS "Demo teachers can view sample students" ON public.users;
CREATE POLICY "Demo teachers can view sample students" ON public.users FOR SELECT TO authenticated
USING (cheatlock_private.current_user_is_demo() AND cheatlock_private.current_user_role() = 'teacher' AND is_demo AND role = 'student' AND class_id = cheatlock_private.current_user_class_id());

DROP POLICY IF EXISTS "Demo class isolation" ON public.classes;
CREATE POLICY "Demo class isolation" ON public.classes AS RESTRICTIVE FOR ALL TO authenticated
USING (NOT cheatlock_private.current_user_is_demo() OR (is_demo AND (id = cheatlock_private.current_user_class_id() OR teacher_id = auth.uid())))
WITH CHECK (NOT cheatlock_private.current_user_is_demo() OR (is_demo AND teacher_id = auth.uid()));

DROP POLICY IF EXISTS "Demo exam isolation" ON public.exams;
CREATE POLICY "Demo exam isolation" ON public.exams AS RESTRICTIVE FOR ALL TO authenticated
USING (NOT cheatlock_private.current_user_is_demo() OR (is_demo AND (teacher_id = auth.uid() OR class_id = cheatlock_private.current_user_class_id())))
WITH CHECK (NOT cheatlock_private.current_user_is_demo() OR (is_demo AND teacher_id = auth.uid() AND class_id = cheatlock_private.current_user_class_id()));

CREATE OR REPLACE FUNCTION cheatlock_private.scope_demo_exam()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF cheatlock_private.current_user_is_demo() THEN
    IF NEW.teacher_id IS DISTINCT FROM auth.uid() OR (NEW.class_id IS NOT NULL AND NEW.class_id IS DISTINCT FROM cheatlock_private.current_user_class_id()) THEN
      RAISE EXCEPTION 'Demo exams must stay in the sample classroom';
    END IF;
    NEW.is_demo := true;
    NEW.class_id := cheatlock_private.current_user_class_id();
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION cheatlock_private.scope_demo_exam() FROM PUBLIC;
DROP TRIGGER IF EXISTS scope_demo_exam ON public.exams;
CREATE TRIGGER scope_demo_exam BEFORE INSERT OR UPDATE ON public.exams
FOR EACH ROW EXECUTE FUNCTION cheatlock_private.scope_demo_exam();

DROP POLICY IF EXISTS "Demo teachers can delete sample exams" ON public.exams;
CREATE POLICY "Demo teachers can delete sample exams" ON public.exams FOR DELETE TO authenticated
USING (cheatlock_private.current_user_is_demo() AND is_demo AND teacher_id = auth.uid());

DROP POLICY IF EXISTS "Demo question isolation" ON public.questions;
CREATE POLICY "Demo question isolation" ON public.questions AS RESTRICTIVE FOR ALL TO authenticated
USING (cheatlock_private.demo_can_access_exam(exam_id)) WITH CHECK (cheatlock_private.demo_can_access_exam(exam_id));

DROP POLICY IF EXISTS "Demo attempt isolation" ON public.exam_attempts;
CREATE POLICY "Demo attempt isolation" ON public.exam_attempts AS RESTRICTIVE FOR ALL TO authenticated
USING (cheatlock_private.demo_can_access_exam(exam_id)) WITH CHECK (cheatlock_private.demo_can_access_exam(exam_id));

DROP POLICY IF EXISTS "Demo violation isolation" ON public.violations;
CREATE POLICY "Demo violation isolation" ON public.violations AS RESTRICTIVE FOR ALL TO authenticated
USING (NOT cheatlock_private.current_user_is_demo() OR EXISTS (SELECT 1 FROM public.exam_attempts a WHERE a.id = attempt_id AND cheatlock_private.demo_can_access_exam(a.exam_id)))
WITH CHECK (NOT cheatlock_private.current_user_is_demo() OR EXISTS (SELECT 1 FROM public.exam_attempts a WHERE a.id = attempt_id AND cheatlock_private.demo_can_access_exam(a.exam_id)));

DROP POLICY IF EXISTS "Demo log isolation" ON public.proctoring_logs;
CREATE POLICY "Demo log isolation" ON public.proctoring_logs AS RESTRICTIVE FOR ALL TO authenticated
USING (NOT cheatlock_private.current_user_is_demo() OR EXISTS (SELECT 1 FROM public.exam_attempts a WHERE a.id = attempt_id AND cheatlock_private.demo_can_access_exam(a.exam_id)))
WITH CHECK (NOT cheatlock_private.current_user_is_demo() OR EXISTS (SELECT 1 FROM public.exam_attempts a WHERE a.id = attempt_id AND cheatlock_private.demo_can_access_exam(a.exam_id)));

DROP POLICY IF EXISTS "Demo report isolation" ON public.reports;
CREATE POLICY "Demo report isolation" ON public.reports AS RESTRICTIVE FOR ALL TO authenticated
USING (NOT cheatlock_private.current_user_is_demo() OR EXISTS (SELECT 1 FROM public.exam_attempts a WHERE a.id = attempt_id AND cheatlock_private.demo_can_access_exam(a.exam_id)))
WITH CHECK (NOT cheatlock_private.current_user_is_demo() OR EXISTS (SELECT 1 FROM public.exam_attempts a WHERE a.id = attempt_id AND cheatlock_private.demo_can_access_exam(a.exam_id)));

-- The public student account can reset only its own sample attempts.
CREATE OR REPLACE FUNCTION public.reset_demo_attempts()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF NOT cheatlock_private.current_user_is_demo() OR cheatlock_private.current_user_role() <> 'student' THEN
    RAISE EXCEPTION 'Only the sample student can reset demo attempts';
  END IF;
  DELETE FROM public.exam_attempts a USING public.exams e
  WHERE a.student_id = auth.uid() AND a.exam_id = e.id AND e.is_demo
    AND e.class_id = cheatlock_private.current_user_class_id();
END;
$$;
REVOKE ALL ON FUNCTION public.reset_demo_attempts() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.reset_demo_attempts() TO authenticated;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['exam_attempts', 'violations'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = t) THEN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', t);
    END IF;
  END LOOP;
END;
$$;

COMMIT;
