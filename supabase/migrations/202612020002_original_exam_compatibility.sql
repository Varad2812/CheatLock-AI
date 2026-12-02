-- The original exam page loads assigned active questions before creating an attempt.
-- Keep RLS and the existing public demo classroom isolation in force.
BEGIN;
DROP POLICY IF EXISTS "Students can load assigned active exam questions" ON public.questions;
CREATE POLICY "Students can load assigned active exam questions"
ON public.questions FOR SELECT TO authenticated
USING (
  cheatlock_private.current_user_role() = 'student'
  AND EXISTS (
    SELECT 1 FROM public.exams e
    WHERE e.id = questions.exam_id
      AND e.is_active
      AND (e.class_id IS NULL OR e.class_id = cheatlock_private.current_user_class_id())
  )
);
-- Demo accounts use the normal attempt history; no special reset operation.
DROP FUNCTION IF EXISTS public.reset_demo_attempts();
COMMIT;
