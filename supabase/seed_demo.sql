-- Run after creating and confirming these two NEW demo users in Supabase Auth.
-- No existing personal accounts, classes, exams, or attempts are changed.
BEGIN;
DO $$
DECLARE student_uuid uuid; teacher_uuid uuid;
BEGIN
  SELECT id INTO STRICT student_uuid FROM auth.users WHERE email = 'cheatlock.demo.student@example.com';
  SELECT id INTO STRICT teacher_uuid FROM auth.users WHERE email = 'cheatlock.demo.teacher@example.com';

  IF EXISTS (SELECT 1 FROM public.exams WHERE teacher_id IN (student_uuid, teacher_uuid) AND NOT is_demo)
     OR EXISTS (SELECT 1 FROM public.exam_attempts WHERE student_id IN (student_uuid, teacher_uuid) AND exam_id IN (SELECT id FROM public.exams WHERE NOT is_demo)) THEN
    RAISE EXCEPTION 'These accounts have non-demo records; refusing to repurpose them';
  END IF;

  INSERT INTO public.classes (id, name, description, teacher_id, is_demo)
  VALUES ('28120000-0000-4000-8000-000000000001', 'CheatLock Demo Classroom', 'Shared sample classroom for public demo accounts.', teacher_uuid, true)
  ON CONFLICT (id) DO UPDATE SET teacher_id = EXCLUDED.teacher_id WHERE classes.is_demo;

  IF NOT EXISTS (SELECT 1 FROM public.classes WHERE id = '28120000-0000-4000-8000-000000000001' AND is_demo) THEN
    RAISE EXCEPTION 'Demo classroom ID belongs to existing data';
  END IF;

  UPDATE public.users SET role = 'student', full_name = 'Demo Student', is_demo = true,
    class_id = '28120000-0000-4000-8000-000000000001' WHERE id = student_uuid;
  UPDATE public.users SET role = 'teacher', full_name = 'Demo Teacher', is_demo = true,
    class_id = '28120000-0000-4000-8000-000000000001' WHERE id = teacher_uuid;

  INSERT INTO public.exams (id, title, description, teacher_id, class_id, duration_minutes, total_marks, proctoring_strictness, is_active, is_demo)
  VALUES
    ('28120000-0000-4000-8000-000000000002', 'Demo: Computer Science Basics', 'A short sample quiz to try the real exam and reporting workflow.', teacher_uuid, '28120000-0000-4000-8000-000000000001', 15, 100, 0.7, true, true),
    ('28120000-0000-4000-8000-000000000003', 'Demo: Web Fundamentals', 'A sample draft exam. The demo teacher can edit its questions and publish it.', teacher_uuid, '28120000-0000-4000-8000-000000000001', 15, 100, 0.7, false, true)
  ON CONFLICT (id) DO UPDATE SET title = EXCLUDED.title, description = EXCLUDED.description, teacher_id = EXCLUDED.teacher_id, class_id = EXCLUDED.class_id
  WHERE exams.is_demo;

  IF (SELECT count(*) FROM public.exams WHERE id IN ('28120000-0000-4000-8000-000000000002', '28120000-0000-4000-8000-000000000003') AND is_demo) <> 2 THEN
    RAISE EXCEPTION 'A demo exam ID belongs to existing data';
  END IF;

  INSERT INTO public.questions (id, exam_id, question_text, question_type, options, correct_answer, marks, order_index)
  VALUES
    ('28120000-0000-4000-8000-000000000011', '28120000-0000-4000-8000-000000000002', 'Which data structure follows first in, first out (FIFO)?', 'multiple_choice', '["Stack", "Queue", "Tree", "Graph"]', 'Queue', 50, 0),
    ('28120000-0000-4000-8000-000000000012', '28120000-0000-4000-8000-000000000002', 'What is the worst-case time complexity of binary search on a sorted array?', 'multiple_choice', '["O(1)", "O(log n)", "O(n)", "O(n squared)"]', 'O(log n)', 50, 1),
    ('28120000-0000-4000-8000-000000000013', '28120000-0000-4000-8000-000000000003', 'Which protocol encrypts web traffic?', 'multiple_choice', '["HTTP", "HTTPS", "FTP", "Telnet"]', 'HTTPS', 50, 0),
    ('28120000-0000-4000-8000-000000000014', '28120000-0000-4000-8000-000000000003', 'Which HTTP status code means Not Found?', 'multiple_choice', '["200", "301", "404", "500"]', '404', 50, 1)
  ON CONFLICT (id) DO NOTHING;
END;
$$;
COMMIT;
