import { fileURLToPath } from 'node:url'
import { preview } from 'vite'

export default async function globalSetup() {
  const root = fileURLToPath(new URL('../', import.meta.url))
  const server = await preview({
    root,
    preview: { host: '127.0.0.1', port: 0, open: false },
  })
  const address = server.httpServer.address()
  if (!address || typeof address === 'string') {
    await server.close()
    throw new Error('Vite preview did not bind a TCP port')
  }
  process.env.TARO_EDITOR_BASE_URL = `http://127.0.0.1:${address.port}`
  return async () => {
    await server.close()
  }
}
