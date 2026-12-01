'use client';

import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { supabase } from '../../../utils/supabase';
import toast from 'react-hot-toast';
import Link from 'next/link';
import { Lock, Mail, ArrowLeft } from 'lucide-react';

const demoAccounts = [
  {
    role: 'Student',
    email: process.env.NEXT_PUBLIC_DEMO_STUDENT_EMAIL || '',
    password: process.env.NEXT_PUBLIC_DEMO_STUDENT_PASSWORD || '',
  },
  {
    role: 'Teacher',
    email: process.env.NEXT_PUBLIC_DEMO_TEACHER_EMAIL || '',
    password: process.env.NEXT_PUBLIC_DEMO_TEACHER_PASSWORD || '',
  },
].filter((account) => account.email && account.password);

export default function Login() {
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [loading, setLoading] = useState(false);

  async function handleLogin(e: React.FormEvent) {
    e.preventDefault();
    setLoading(true);

    try {
      const { data, error } = await supabase.auth.signInWithPassword({
        email: email.trim(),
        password,
      });

      if (error) throw error;

      const { data: user, error: profileError } = await supabase
        .from('users')
        .select('role')
        .eq('id', data.user.id)
        .single();

      if (profileError) throw profileError;
      if (!user) throw new Error('Your account profile is not ready. Please contact the project owner.');

      toast.success('Welcome back!');

      if (user) {
        switch (user.role) {
          case 'admin':
            router.push('/admin/dashboard');
            break;
          case 'teacher':
            router.push('/teacher/dashboard');
            break;
          case 'examiner':
            router.push('/examiner/dashboard');
            break;
          case 'student':
            router.push('/student/dashboard');
            break;
        }
      }
    } catch (error: any) {
      toast.error(error.message || 'Login failed');
    } finally {
      setLoading(false);
    }
  }

  return (
    <div className="min-h-screen flex items-center justify-center p-4 bg-gradient-to-br from-blue-50 via-white to-purple-50">
      <div className="max-w-md w-full">
        <Link
          href="/"
          className="inline-flex items-center gap-2 text-gray-600 hover:text-gray-900 mb-8 transition-colors"
        >
          <ArrowLeft className="w-4 h-4" />
          Back to home
        </Link>

        <div className="bg-white rounded-2xl shadow-xl p-8 border border-gray-100">
          <div className="text-center mb-8">
            <div className="w-16 h-16 bg-gradient-to-br from-blue-600 to-purple-600 rounded-2xl flex items-center justify-center mx-auto mb-4">
              <Lock className="w-8 h-8 text-white" />
            </div>
            <h1 className="text-3xl font-bold mb-2">Welcome Back</h1>
            <p className="text-gray-600">Sign in to your account</p>
          </div>
          
          {demoAccounts.length > 0 && (
            <section aria-label="Demo accounts" className="mb-6 rounded-xl border border-blue-200 bg-blue-50 p-4">
              <h2 className="font-semibold text-blue-950">Try a demo account</h2>
              <p className="mt-1 text-sm text-blue-900">Shared sample classroom. Camera and microphone recording are off for these public demo accounts.</p>
              <div className="mt-3 space-y-3">
                {demoAccounts.map((account) => (
                  <div key={account.role} className="rounded-lg bg-white p-3 text-sm">
                    <div className="mb-2 flex items-center justify-between gap-2">
                      <strong>{account.role}</strong>
                      <button type="button" onClick={() => { setEmail(account.email); setPassword(account.password); }} className="font-semibold text-blue-700 hover:underline">
                        Use {account.role.toLowerCase()} demo
                      </button>
                    </div>
                    <p className="break-all">Email: <code>{account.email}</code></p>
                    <p>Password: <code>{account.password}</code></p>
                  </div>
                ))}
              </div>
            </section>
          )}

          <form onSubmit={handleLogin} className="space-y-5">
            <div>
              <label htmlFor="login-email" className="block text-sm font-semibold mb-2 text-gray-700">Email Address</label>
              <div className="relative">
                <Mail className="absolute left-3 top-1/2 -translate-y-1/2 w-5 h-5 text-gray-400" />
                <input
                  type="email"
                  id="login-email"
                  autoComplete="username"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  className="w-full pl-11 pr-4 py-3 border border-gray-300 rounded-xl focus:ring-2 focus:ring-blue-500 focus:border-transparent transition-all"
                  placeholder="you@example.com"
                  required
                />
              </div>
            </div>

            <div>
              <label htmlFor="login-password" className="block text-sm font-semibold mb-2 text-gray-700">Password</label>
              <div className="relative">
                <Lock className="absolute left-3 top-1/2 -translate-y-1/2 w-5 h-5 text-gray-400" />
                <input
                  type="password"
                  id="login-password"
                  autoComplete="current-password"
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  className="w-full pl-11 pr-4 py-3 border border-gray-300 rounded-xl focus:ring-2 focus:ring-blue-500 focus:border-transparent transition-all"
                  placeholder="••••••••"
                  required
                />
              </div>
            </div>

            <button
              type="submit"
              disabled={loading}
              className="w-full py-3 bg-gradient-to-r from-blue-600 to-purple-600 text-white rounded-xl hover:from-blue-700 hover:to-purple-700 disabled:opacity-50 disabled:cursor-not-allowed transition-all shadow-lg hover:shadow-xl transform hover:-translate-y-0.5 font-semibold"
            >
              {loading ? (
                <span className="flex items-center justify-center gap-2">
                  <div className="w-5 h-5 border-2 border-white border-t-transparent rounded-full animate-spin"></div>
                  Signing in...
                </span>
              ) : (
                'Sign In'
              )}
            </button>
          </form>

          <div className="mt-6 text-center">
            <p className="text-gray-600">
              Don't have an account?{' '}
              <Link href="/auth/register" className="text-blue-600 hover:text-blue-700 font-semibold">
                Create one
              </Link>
            </p>
          </div>
        </div>
      </div>
    </div>
  );
}
