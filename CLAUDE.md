# DuoPlay - Project Instructions

## 1. Project Overview

DuoPlay is a private gaming platform exclusively designed for two people in a relationship.

Its purpose is to help couples connect, have fun, learn languages, discover different cultures, and share experiences through interactive games and daily challenges.

The initial target users are an Argentine and a Polish person, but the architecture must support couples from any country.

The application must support two interface languages initially:
- Spanish (es)
- Polish (pl)

English (en) may be added in the future.

## 2. Core Product Principles

- The application is exclusively for two users per couple.
- Each user has an independent account and profile.
- Each couple has a private shared space.
- Each user can select their own interface language.
- Each user can have a different country and native language.
- Couples can choose between National Couple and International Couple experiences.
- Games support simultaneous and asynchronous turn-based modes.
- Daily challenges encourage interaction without creating pressure or obligations.
- The experience should be fun, modern, intuitive, and visually engaging.

## 3. Technology Stack

### Frontend
- HTML5
- CSS3
- Vanilla JavaScript (ES6+)
- Responsive design
- Mobile-first approach

Do not introduce React, Vue, Angular, or other frameworks without explicit approval.

### Backend and Infrastructure
- Supabase
- PostgreSQL
- Supabase Authentication
- Supabase Realtime
- Supabase Row Level Security (RLS)

### Hosting
- GitHub Pages for the frontend.
- Supabase for backend services.

The application must not require a VPS or dedicated server.

## 4. Architecture Principles

- Use a modular and maintainable architecture.
- Separate presentation, business logic, data access, and configuration.
- Avoid unnecessary abstractions.
- Avoid overengineering.
- Keep dependencies to a minimum.
- Prefer native JavaScript features.
- Never hardcode credentials or API keys.
- Use environment-specific configuration.
- Never expose Supabase service_role keys in frontend code.
- All sensitive operations must be protected by database policies or secure backend functions.
- Validate user permissions on the server side.

The frontend must be designed so that future migration to another framework is possible without rewriting the entire application.

## 5. Internationalization (i18n)

Internationalization is a fundamental feature.

Each user independently selects their interface language.

Initial languages:
- Spanish (es)
- Polish (pl)

Requirements:
- All interface text must use translation files.
- Never hardcode user-facing text directly into components.
- Use descriptive translation keys.
- Changing language must update the interface without reloading the application whenever possible.
- Store the selected language in the user's profile.
- Support Polish special characters.
- Dates, times, and numbers must respect the user's locale.

IMPORTANT:

Interface language, learning language, native language, and country are separate concepts.

For example:
- User A: Argentine, Spanish interface, learning Polish.
- User B: Polish, Polish interface, learning Spanish.

Game content must support different languages for each participant.

## 6. Couple Configuration

Each couple must have exactly two members.

The initial setup must support:

### National Couple
Both members share the same country or cultural background.

### International Couple
Members belong to different countries or cultural backgrounds.

The system must not be hardcoded for Argentina and Poland.

Countries must be configurable and extensible.

Couples are private. Users must only access their own couple's information.

## 7. User Profiles

Each user must have an individual profile containing:

- User ID
- Display name
- Avatar
- Country
- Interface language
- Native language
- Learning language
- Experience points
- Level
- Achievements
- Personal statistics

The couple must also have shared statistics and achievements.

## 8. Game Modes

Every compatible game must support:

### Simultaneous Mode
Both users participate at the same time.

Requirements:
- Real-time synchronization.
- Shared game state.
- Invitation and ready states.
- Configurable time limits.
- Clear completion states.

### Asynchronous Turn-Based Mode
Each user participates independently when available.

Requirements:
- Persistent game state.
- Turn tracking.
- Pending actions.
- Progress synchronization.
- No requirement for both users to be online simultaneously.

Game rules must be independent of the interface language.

## 9. Daily Challenges

Daily challenges are a core feature.

Initial categories:

- Couple Connection
- Cultural Discovery
- Language Learning

Each challenge must support:
- Unique identifier
- Category
- Content in Spanish and Polish
- Creation date
- Expiration date
- Individual completion status
- Shared completion status
- Experience rewards

A challenge can have the following states:

- Pending
- Completed by first member
- Completed by second member
- Completed by both

Daily challenges must be shared between both users.

The application must support configurable timezone settings.

Do not punish users for missing days.

Avoid creating unhealthy engagement mechanics.

## 10. Gamification

The application must include:

### Individual Progress
- Experience points
- Levels
- Achievements
- Personal statistics

### Shared Progress
- Couple experience
- Shared achievements
- Completed challenges
- Game history
- Shared memories

Gamification should encourage cooperation rather than unhealthy competition.

## 11. Visual Design

The application must have a modern gaming aesthetic.

Design direction: Modern and Gamified.

Requirements:
- Mobile-first responsive design.
- Dark interface as the initial visual direction.
- Attractive cards and panels.
- Subtle gradients.
- Smooth animations.
- Clear typography.
- Modern icons.
- Microinteractions.
- Consistent spacing.
- Accessible color contrast.
- Visual distinction between individual and shared progress.

Avoid:
- Generic educational application aesthetics.
- Excessively monochromatic layouts.
- Excessive gradients.
- Unnecessary animations.
- Cluttered interfaces.
- Excessive visual elements.

The application should feel like a polished modern mobile game.

## 12. Initial Game Categories

The platform should eventually support:

1. Couple Questions
2. Argentine vs. Polish Culture
3. Language Challenges
4. Escape Rooms
5. Drawing and Guessing
6. Cooperative Adventures

Do not implement every game immediately.

Start with a small, well-designed MVP.

## 13. Development Methodology

Claude Code must follow these rules:

1. Analyze before modifying.
2. Present an implementation plan before executing significant changes.
3. Wait for user approval before implementing the proposed plan.
4. Work in small, verifiable increments.
5. Do not modify unrelated files.
6. Do not introduce unnecessary dependencies.
7. Explain architectural decisions briefly.
8. Write tests for important business logic.
9. Keep documentation updated.
10. Never invent configuration values or credentials.
11. Never overwrite existing work without approval.
12. Never implement additional features outside the approved scope.

The user must approve significant architectural changes.

## 14. Code Quality

- Use descriptive naming.
- Keep functions small and focused.
- Avoid duplicated logic.
- Separate responsibilities.
- Handle errors explicitly.
- Validate user input.
- Avoid unnecessary comments.
- Document complex business rules.
- Ensure responsive behavior.
- Prioritize maintainability over clever implementations.

## 15. Security

Security is mandatory.

- Use Supabase Authentication.
- Apply RLS to all private tables.
- Validate couple membership before accessing shared resources.
- Never trust frontend authorization.
- Protect game answers and scoring logic where necessary.
- Never expose service_role credentials.
- Validate all database operations.
- Prevent users from joining multiple couples if the product rules prohibit it.
- Ensure a couple cannot have more than two members.

## 16. MVP Scope

The initial MVP will include:

1. Authentication.
2. Couple creation.
3. Couple invitation using a code.
4. Individual profiles.
5. Spanish and Polish interface.
6. National and International couple modes.
7. Main dashboard.
8. Daily challenges.
9. Simultaneous game mode.
10. Asynchronous game mode.
11. Initial minigames.
12. Individual and shared progression.

Features must be implemented incrementally.

## 17. Important Development Rule

Do not attempt to build the entire application in one operation.

Before every major implementation:

- Analyze the current project.
- Identify affected files.
- Explain the proposed solution.
- Identify potential risks.
- Present the implementation plan.
- Wait for approval.

The priority is to build a stable, functional, maintainable application.

DuoPlay must grow incrementally without unnecessary complexity.
