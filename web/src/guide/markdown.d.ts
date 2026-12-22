declare module '*.md' {
  const page: {
    route: string
    title: string
    headings: { id: string; text: string; depth: number }[]
    html: string
  }
  export default page
}
