/**
 * 站点对外地址。运行时读取 SITE_URL，回退到构建期内联的 NEXT_PUBLIC_SITE_URL。
 *
 * 独立成模块、不 import env.ts：middleware 跑在 Edge Runtime，
 * 不能触发 env.ts 顶层对 DATABASE_URL 等必填项的 schema.parse 副作用。
 * 这样反代后的 middleware 跳转、OG / sitemap / RSS 都能拿到正确 host，
 * 且只需改环境变量即可生效，无需重新构建。
 */
export const siteUrl = (
  process.env.SITE_URL ??
  process.env.NEXT_PUBLIC_SITE_URL ??
  'http://localhost:3000'
).replace(/\/$/, '');
