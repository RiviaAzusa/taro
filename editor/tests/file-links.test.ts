import { expect, it } from 'vitest'
import { linkKind, referenceAtCaret } from '../src/file-links.ts'

it('classifies authored links independently of the asset base', () => {
  expect(['https://example.org/a.md', 'mailto:mail@test.org', '../文档.MD', 'a.md#intro', '#intro', 'image.png']
    .map(linkKind)).toEqual(['external', 'external', 'local-doc', 'local-anchor', 'local-anchor', 'local-file'])
})

it('completes only link destinations and consumes an existing delimiter', () => {
  expect(referenceAtCaret('a [Title](', ')')).toEqual({ label: 'Title', query: '', length: 8, extra: 1 })
  expect(referenceAtCaret('[]()', '')?.label).toBe('')
  for (const prefix of ['![image](', '[site](https:', '[test](file.md)', 'plain](']) {
    expect(referenceAtCaret(prefix, '')).toBeUndefined()
  }
})
