import names from './coverage.module.css'

// All class names are local to this tab, including dynamic heatmap colours.
export const cx = value => String(value || '').split(/\s+/).map(name => names[name]).filter(Boolean).join(' ')
