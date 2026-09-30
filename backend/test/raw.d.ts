// Vite's ?raw imports (used for CSV fixtures). Kept in a script file so the wildcard declaration is global.
declare module '*?raw' {
  const content: string;
  export default content;
}
