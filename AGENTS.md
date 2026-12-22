# figma-make-app

WareMap has a React + Vite frontend in `frontend/`, a Spring Boot backend in `backend/`, and Flyway migrations in `database/`.

## Development Server

A Vite development server is **already running** on `$PORT` (default 8443). You don't need to start it manually.

- Preview URL: The user can access the running app through the preview panel
- Hot reload: Changes to source files are reflected immediately

## Project Structure

This is the canonical project structure. Start with task-relevant files below. Only follow imports or inspect other files when required, when a documented path is missing, or when the repository contradicts this guide.

- `frontend/src/main.tsx` mounts React into `frontend/index.html`. The application component lives under `frontend/src/app/`.
- `frontend/src/index.css` contains the Tailwind CSS v4 import and global styles.
- `frontend/package.json` and `frontend/vite.config.ts` govern frontend dependencies, tests and build scripts. Run npm commands from `frontend/`.
- `backend/pom.xml` configures the Java 25 Spring Boot backend.
- `database/pom.xml` and `database/migrations/` govern schema changes through Flyway.
- `.nvmrc` pins Node.js 24.13.1 for contributors and GitHub Pages. `.mise.toml` sets the same Node.js version and the pnpm version for Figma Make.

## Dependencies

- Runtime: React 19 and React DOM 19
- Styling: Tailwind CSS v4 with the `@tailwindcss/vite` plugin
- Build tooling: Vite 8, TypeScript 5.7, and `@vitejs/plugin-react`
- Formatting: oxfmt

## Styling

`frontend/vite.config.ts` configures Tailwind CSS v4 through `@tailwindcss/vite`. Use Tailwind utilities in JSX and put global CSS and Tailwind v4 theme customization in `frontend/src/index.css`. Keep CSS `@import` statements first, followed by any `@font-face` rules and font-family defaults.
