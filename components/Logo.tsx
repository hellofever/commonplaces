// The Commonplaces mark (source: public/cp-logo.svg) -- one logo for mobile and desktop.
// Inlined rather than <img> so the outline can follow the theme (black on light,
// white on dark); the red fold stays brand red in both.
export function Logo({ className }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      xmlns="http://www.w3.org/2000/svg"
      className={className}
      role="img"
      aria-label="Commonplaces"
    >
      <path d="M8 18V2L16 6V22L8 18Z" fill="#FF2139" />
      <path
        d="M1 6V22L8 18L16 22L23 18V2L16 6L8 2L1 6Z"
        stroke="black"
        strokeWidth="2"
        strokeLinecap="round"
        strokeLinejoin="round"
        className="dark:stroke-white"
      />
    </svg>
  );
}
