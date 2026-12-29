const names = new Intl.DisplayNames('en-GB', { type: 'language' })

/** "Russian" for "ru". */
export const languageName = (id: string) => names.of(id) ?? id
