// Integration check for the dedicated demo classroom. Never uses a personal account.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { randomUUID } from 'node:crypto';
import { createClient } from '@supabase/supabase-js';

const env = Object.fromEntries(readFileSync(new URL('../.env.local', import.meta.url), 'utf8')
  .split('\n').filter(line => line && !line.startsWith('#') && line.includes('='))
  .map(line => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)]));
const client = () => createClient(env.NEXT_PUBLIC_SUPABASE_URL, env.NEXT_PUBLIC_SUPABASE_ANON_KEY,
  { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false } });
const student = client();
const teacher = client();
const ok = (result, label) => {
  if (result.error) throw new Error(`${label}: ${result.error.message}`);
  return result.data;
};
const pass = label => console.log(`PASS ${label}`);
let testExam;
let realtimeChannel;

try {
  const studentAuth = ok(await student.auth.signInWithPassword({
    email: env.NEXT_PUBLIC_DEMO_STUDENT_EMAIL, password: env.NEXT_PUBLIC_DEMO_STUDENT_PASSWORD,
  }), 'Student login');
  const teacherAuth = ok(await teacher.auth.signInWithPassword({
    email: env.NEXT_PUBLIC_DEMO_TEACHER_EMAIL, password: env.NEXT_PUBLIC_DEMO_TEACHER_PASSWORD,
  }), 'Teacher login');
  pass('real student and teacher authentication');

  for (const [api, id, role] of [[student, studentAuth.user.id, 'student'], [teacher, teacherAuth.user.id, 'teacher']]) {
    const profile = ok(await api.from('users').select('id,role,is_demo,class_id').eq('id', id).single(), 'Demo profile');
    assert.equal(profile.role, role);
    assert.equal(profile.is_demo, true);
    assert.ok(profile.class_id);
    assert.deepEqual(ok(await api.from('users').select('id').eq('is_demo', false), 'Profile isolation'), []);
    assert.deepEqual(ok(await api.from('exams').select('id').eq('is_demo', false), 'Exam isolation'), []);
    assert.ok(ok(await api.from('classes').select('is_demo'), 'Class isolation').every(row => row.is_demo));
  }
  pass('demo accounts cannot read previous profiles, exams, or classrooms');

  const priorAttempts = ok(await student.from('exam_attempts').select('id'), 'Initial demo attempts');
  assert.equal(priorAttempts.length, 0, 'Run this pre-launch test only when the sample student has no attempts.');

  const badClass = await teacher.from('exams').insert({ title: 'Rejected scope test', teacher_id: teacherAuth.user.id,
    class_id: randomUUID(), duration_minutes: 5, total_marks: 100 });
  assert.ok(badClass.error, 'Demo teacher must not create exams outside the sample classroom.');
  pass('demo teacher cannot assign an exam outside the sample classroom');

  testExam = ok(await teacher.from('exams').insert({ title: `Deployment verification ${randomUUID()}`,
    teacher_id: teacherAuth.user.id, duration_minutes: 5, total_marks: 100, is_active: false,
  }).select('*').single(), 'Create sample test exam');
  assert.equal(testExam.is_demo, true);
  assert.equal(testExam.teacher_id, teacherAuth.user.id);
  assert.ok(testExam.class_id);

  const questions = ok(await teacher.from('questions').insert([
    { exam_id: testExam.id, question_text: 'Sample verification: select Queue.', options: ['Stack', 'Queue'], correct_answer: 'Queue', marks: 50, order_index: 0 },
    { exam_id: testExam.id, question_text: 'Sample verification: select HTTPS.', options: ['HTTP', 'HTTPS'], correct_answer: 'HTTPS', marks: 50, order_index: 1 },
  ]).select('*'), 'Create test questions');
  ok(await teacher.from('exams').update({ is_active: true }).eq('id', testExam.id), 'Publish test exam');
  assert.equal(ok(await student.from('exams').select('id').eq('id', testExam.id), 'Published exam visibility').length, 1);
  assert.deepEqual(ok(await student.from('questions').select('id').eq('exam_id', testExam.id), 'Pre-attempt question protection'), []);
  pass('teacher creates and publishes a sample exam; questions stay protected before starting');

  const attempt = ok(await student.from('exam_attempts').insert({ exam_id: testExam.id,
    student_id: studentAuth.user.id, status: 'in_progress' }).select('*').single(), 'Start test attempt');
  assert.equal(ok(await student.from('questions').select('id').eq('exam_id', testExam.id), 'Load started exam questions').length, 2);
  pass('student starts an attempt and loads its questions');

  let eventResolve;
  const eventPromise = new Promise(resolve => { eventResolve = resolve; });
  let changesReadyResolve;
  let changesReadyReject;
  const changesReady = new Promise((resolve, reject) => { changesReadyResolve = resolve; changesReadyReject = reject; });
  realtimeChannel = teacher.channel(`deployment-check-${randomUUID()}`).on('system', {}, payload => {
    if (payload.extension === 'postgres_changes' && payload.status === 'ok') changesReadyResolve();
    if (payload.extension === 'postgres_changes' && payload.status === 'error') changesReadyReject(new Error(payload.message || 'Postgres Changes failed'));
  }).on('postgres_changes',
    { event: 'INSERT', schema: 'public', table: 'violations', filter: `attempt_id=eq.${attempt.id}` }, eventResolve);
  await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('Realtime subscription timed out')), 15000);
    realtimeChannel.subscribe(status => {
      if (status === 'SUBSCRIBED') { clearTimeout(timer); resolve(); }
      if (status === 'CHANNEL_ERROR' || status === 'TIMED_OUT') { clearTimeout(timer); reject(new Error(`Realtime ${status}`)); }
    });
  });
  await Promise.race([changesReady, new Promise((_, reject) => setTimeout(() => reject(new Error('Postgres Changes readiness timed out')), 15000))]);
  const violation = ok(await student.from('violations').insert({ attempt_id: attempt.id, violation_type: 'tab_switch', severity: 0.1,
    description: 'Synthetic deployment verification event', metadata: { deployment_check: true } }).select('id').single(), 'Record sample violation');
  assert.equal(ok(await teacher.from('violations').select('id').eq('id', violation.id), 'Teacher can read sample event').length, 1);
  const event = await Promise.race([eventPromise, new Promise((_, reject) => setTimeout(() => reject(new Error('Realtime event timed out')), 15000))]);
  assert.equal(event.new.attempt_id, attempt.id);
  pass('sample monitoring event reaches the teacher through Supabase Realtime');

  ok(await student.from('proctoring_logs').insert({ attempt_id: attempt.id,
    tab_active: true, window_focused: true, keystroke_pattern: { deployment_check: true } }), 'Sample proctoring log');
  ok(await student.from('exam_attempts').update({ status: 'completed', submitted_at: new Date().toISOString(),
    final_score: 100, answers: Object.fromEntries(questions.map(q => [q.id, q.correct_answer])), violation_count: 1,
  }).eq('id', attempt.id), 'Submit test attempt');
  const report = ok(await teacher.from('exam_attempts')
    .select('id,status,final_score,student:users!exam_attempts_student_id_fkey(full_name),exam:exams(title)')
    .eq('id', attempt.id).single(), 'Read teacher report');
  assert.equal(report.status, 'completed');
  assert.equal(report.final_score, 100);
  assert.equal(report.student.full_name, 'Demo Student');
  assert.equal(report.exam.title, testExam.title);
  pass('real submission persists and the teacher can read its sample report');

  assert.ok((await teacher.rpc('reset_demo_attempts')).error, 'Teacher must not reset student attempts.');
  ok(await student.rpc('reset_demo_attempts'), 'Reset only the new demo attempt');
  assert.deepEqual(ok(await student.from('exam_attempts').select('id'), 'Verify sample reset'), []);
  pass('student reset is scoped to sample attempts and unavailable to the teacher');
} finally {
  if (realtimeChannel) await teacher.removeChannel(realtimeChannel);
  // This exact exam was created above for this check. Never deletes pre-existing exams.
  if (testExam?.is_demo && testExam.id) {
    ok(await teacher.from('exams').delete().eq('id', testExam.id).eq('is_demo', true), 'Remove newly created test fixture');
  }
  await Promise.all([student.auth.signOut(), teacher.auth.signOut()]);
}
console.log('Demo integration checks passed; pre-existing records were not changed.');
