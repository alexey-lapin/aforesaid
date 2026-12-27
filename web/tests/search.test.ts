import { expect, it } from 'vitest'
import { parts } from '../src/lib/search'

it('marks the found words', () => {
  expect(parts('We cut it.', [[3, 6]])).toEqual([{ text: 'We ', found: false }, { text: 'cut', found: true }, { text: ' it.', found: false }])
  expect(parts('cut', [[0, 3]])).toEqual([{ text: 'cut', found: true }])
})
