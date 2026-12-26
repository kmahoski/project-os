import { PageTitle } from "@/components/page-title";
import Link from "next/link";
import { ArrowLeft } from "lucide-react";

export default function NotFound() {
  return (
    <main className="center">
      <PageTitle missing />
      <section className="auth">
        <div className="brand">
          <span className="mark" aria-hidden /> Project OS
        </div>
        <h1>Page Not Found</h1>
        <p>Check the link or open your workspace to find the project.</p>
        <Link href="/" className="line">
          <ArrowLeft /> Return Home
        </Link>
      </section>
    </main>
  );
}
